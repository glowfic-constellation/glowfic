# frozen_string_literal: true
class Post < ApplicationRecord
  include Concealable
  include Orderable
  include Owable
  include PgSearch::Model
  include Post::Status
  include Presentable
  include Viewable
  include Writable

  belongs_to :board, inverse_of: :posts, optional: false
  belongs_to :section, class_name: 'BoardSection', inverse_of: :posts, optional: true
  belongs_to :last_user, class_name: 'User', inverse_of: false, optional: false
  belongs_to :last_reply, class_name: 'Reply', inverse_of: false, optional: true
  has_one :flat_post, dependent: :destroy
  has_many :replies, inverse_of: :post, dependent: :delete_all
  has_many :reply_drafts, dependent: :destroy

  has_many :post_viewers, inverse_of: :post, dependent: :destroy
  has_many :viewers, through: :post_viewers, source: :user, dependent: :destroy
  has_many :favorites, as: :favorite, inverse_of: :favorite, dependent: :destroy
  has_many :views, class_name: 'Post::View', dependent: :destroy

  has_many :bookmarks, inverse_of: :post, dependent: :destroy
  has_many :bookmarking_users, -> { ordered }, through: :bookmarks, source: :user, dependent: :destroy
  has_many :bookmarked_replies, -> { ordered }, through: :bookmarks, source: :reply, dependent: :destroy

  has_many :post_tags, inverse_of: :post, dependent: :destroy
  has_many :labels, -> { ordered_by_post_tag }, through: :post_tags, source: :label, dependent: :destroy
  has_many :settings, -> { ordered_by_post_tag }, through: :post_tags, source: :setting, dependent: :destroy
  has_many :content_warnings, -> { ordered_by_post_tag }, through: :post_tags, source: :content_warning,
    after_add: :reset_warnings, dependent: :destroy

  has_many :index_posts, inverse_of: :post, dependent: :destroy
  has_many :indexes, inverse_of: :posts, through: :index_posts, dependent: :destroy
  has_many :index_sections, inverse_of: :posts, through: :index_posts, dependent: :destroy

  has_many :notifications, inverse_of: :post, dependent: :destroy

  attr_accessor :is_import
  attr_writer :skip_edited

  validates :subject, presence: true, length: { maximum: 255 }
  validates :description, length: { maximum: 255 }
  validate :valid_board, :valid_board_section

  before_validation :set_last_user, on: :create
  before_create :build_initial_flat_post, :set_timestamps
  before_update :set_timestamps
  after_commit :notify_followers, on: :create
  after_commit :invalidate_caches, on: :update

  NON_EDITED_ATTRS = %w(id created_at updated_at edited_at tagged_at last_user_id last_reply_id section_order)
  NON_TAGGED_ATTRS = %w(icon_id character_alias_id character_id)
  audited except: NON_EDITED_ATTRS, update_with_comment_only: false
  has_associated_audits

  pg_search_scope(
    :search,
    against: %i(
      subject
      content
    ),
    using: { tsearch: { dictionary: "english" } },
  )

  scope :ordered, -> { order(tagged_at: :desc).order(Arel.sql('lower(subject) asc'), id: :asc) }

  scope :ordered_in_section, -> { order(section_order: :asc) }

  scope :ordered_by_id, -> { order(id: :asc) }

  scope :ordered_by_index, -> { order('index_posts.section_order asc') }

  scope :no_tests, -> { where.not(board_id: Board::ID_SITETESTING) }

  # rubocop:disable-next Style/TrailingCommaInArguments
  scope :with_has_content_warnings, -> {
    select(
      <<~SQL.squish
        (
          SELECT tags.id IS NOT NULL FROM tags LEFT JOIN post_tags ON tags.id = post_tags.tag_id
          WHERE tags.type = 'ContentWarning' AND post_tags.post_id = posts.id LIMIT 1
        ) AS has_content_warnings
      SQL
    )
  }

  scope :with_reply_count, -> {
    select('(SELECT COUNT(*) FROM replies WHERE replies.post_id = posts.id) AS reply_count')
  }

  scope :visible_to, ->(user) {
    if posts_fulllocked?(user)
      where('false')
    elsif user
      if user.read_only?
        where(user_id: user.id)
          .or(where(privacy: [:public, :registered]))
          .or(where(privacy: :access_list, id: user.visible_posts))
          .or(where(privacy: :private, id: Post::Author.where(user_id: user.id, joined: true).select(:post_id)))
          .where.not(id: user.blocked_posts)
      else
        where(user_id: user.id)
          .or(where(privacy: [:public, :registered, :full_accounts]))
          .or(where(privacy: :access_list, id: user.visible_posts))
          .or(where(privacy: :private, id: Post::Author.where(user_id: user.id, joined: true).select(:post_id)))
          .where.not(id: user.blocked_posts)
      end
    else
      where(privacy: :public)
    end
  }

  scope :not_ignored_by, ->(user) {
    joins("LEFT JOIN post_views ON post_views.post_id = posts.id AND post_views.user_id = #{user.id}")
      .joins("LEFT JOIN board_views on board_views.board_id = posts.board_id AND board_views.user_id = #{user.id}")
      .where(post_views: { ignored: [nil, false] })
      .where(board_views: { ignored: [nil, false] })
  }

  # Posts in which any of the given characters (IDs or a relation selecting IDs) appear,
  # either in the post itself or in any reply
  scope :with_character, ->(character_ids) {
    where(character_id: character_ids).or(where(id: Reply.where(character_id: character_ids).select(:post_id)))
  }

  # Posts shown on the given user's Favorites page: posts the user favorited, posts in
  # continuities the user favorited, and posts where a favorited user is a joined author.
  # Does not apply visibility, block, ignore or Site testing filtering.
  def self.favorited_by(user)
    favorites = user.favorites
    user_favorites = favorites.where(favorite_type: User.to_s).select(:favorite_id)
    author_posts = Post::Author.where(user_id: user_favorites, joined: true).select(:post_id)
    board_favorites = favorites.where(favorite_type: Board.to_s).select(:favorite_id)
    post_favorites = favorites.where(favorite_type: Post.to_s).select(:favorite_id)
    Post.where(id: author_posts).or(Post.where(id: post_favorites)).or(Post.where(board_id: board_favorites))
  end

  # Posts on which the given user owes a reply, as shown on the Replies Owed page:
  # the user is an author who has not opted out (or, with hidden: true, has opted out),
  # and the post is neither complete nor abandoned. Unless hidden, posts where the user
  # made the last reply are excluded, except for solo posts and posts with a reply draft.
  # Does not apply visibility, block or hiatus filtering.
  def self.replies_owed_by(user, hidden: false)
    ids = Post::Author.where(user_id: user.id, can_owe: !hidden).group(:post_id).pluck(:post_id)
    posts = where(id: ids)
    unless hidden
      drafts = ReplyDraft.where(post_id: posts.select(:id)).where(user: user).pluck(:post_id)
      solo = Post::Author.where(post_id: ids).group(:post_id).having('count(post_id) < 2').pluck(:post_id)
      posts = posts.where.not(last_user: user).or(posts.where(id: (drafts + solo).uniq))
    end
    posts.where.not(status: [:complete, :abandoned])
  end

  # Posts with content the given user has not read, as shown on the Unread page.
  # The user must not have ignored the post or its continuity. A post counts as unread
  # if it was updated after the user last read it. A post the user never opened is
  # unread unless the user marked its continuity read after the post's last update.
  # With opened: true, only posts the user has opened before are included.
  # Does not apply visibility, block or site testing filtering.
  def self.unread_by(user, opened: false)
    posts = not_ignored_by(user)
    posts = posts.where.not(post_views: { read_at: nil }) if opened

    # post view does not exist and (board view does not exist or post has updated since board view read_at)
    no_post_view = posts.where(post_views: { id: nil })
    updated_since_board_read = no_post_view.where(board_views: { read_at: nil })
      .or(no_post_view.where("date_trunc('second', board_views.read_at) < date_trunc('second', posts.tagged_at)"))
    no_post_view = no_post_view.where(board_views: { user_id: nil }).or(updated_since_board_read)

    # post view exists and post has updated since post view read_at
    with_post_view = posts.where.not(post_views: { id: nil })
    with_post_view = with_post_view.where(post_views: { read_at: nil }) # possible if someone ignores and then unignores a post
      .or(with_post_view.where("date_trunc('second', post_views.read_at) < date_trunc('second', posts.tagged_at)"))

    with_post_view.or(no_post_view)
  end

  # How many replies in each of the given posts the user has not read, as { post_id => count }.
  # Uses the same read time as #first_unread_for: when the user last read the post, else when they
  # marked its continuity read. Without either, all its replies are unread. Posts with none are left out.
  def self.unread_reply_counts_for(user, post_ids)
    post_views = Post::View.where(user_id: user.id, post_id: post_ids).where.not(read_at: nil)
    board_views = BoardView.where(user_id: user.id).where.not(read_at: nil)
    Reply.where(post_id: post_ids)
      .joins(:post)
      .joins("LEFT JOIN (#{post_views.to_sql}) AS read_posts ON read_posts.post_id = posts.id")
      .joins("LEFT JOIN (#{board_views.to_sql}) AS read_boards ON read_boards.board_id = posts.board_id")
      .where("replies.created_at > COALESCE(read_posts.read_at, read_boards.read_at, '-infinity')")
      .group(:post_id)
      .count
  end

  def visible_to?(user)
    return false if user&.author_blocking?(self, author_ids)
    return false if self.class.posts_fulllocked?(user)
    return true if privacy_public?
    return false unless user
    return true if privacy_registered? || user.admin?
    return true if privacy_full_accounts? && !user.read_only?
    return true if user.id == user_id
    return joined_post_authors.exists?(user_id: user.id) if privacy_private? # coauthors who have written in it
    return false unless privacy_access_list? # an access list can outlive a change of privacy
    (post_viewers.pluck(:user_id) + [user_id]).include?(user.id)
  end

  def self.posts_fulllocked?(user)
    ENV["POSTS_LOCKED_FULL"].present? && (user.nil? || user.read_only?)
  end

  def has_replies_bookmarked_by?(user)
    return false unless user
    bookmarking_users.where(id: user.id).exists?
  end

  def build_new_reply_for(user, reply_params={})
    draft = ReplyDraft.draft_reply_for(self, user)
    return draft if draft.present?

    reply = Reply.new(reply_params.merge(post: self, user: user))
    return reply if reply_params.present?

    user_replies = replies.where(user_id: user.id).ordered
    if user_replies.exists?
      last_user_reply = user_replies.last
      reply.character_id = last_user_reply.character_id
      reply.character_alias_id = last_user_reply.character_alias_id
    elsif self.user == user
      reply.character_id = self.character_id
      reply.character_alias_id = self.character_alias_id
    elsif user.active_character_id.present?
      reply.character_id = user.active_character_id
    end

    reply.assign_default_icon(user)
    reply
  end

  def first_unread_for(user)
    return @first_unread if @first_unread
    viewed_at = last_read(user) || board.last_read(user)
    return @first_unread = self unless viewed_at
    return unless replies.exists?
    reply = replies.where('created_at > ?', viewed_at).ordered.first
    @first_unread ||= reply
  end

  def last_seen_reply_for(user)
    return @last_seen if @last_seen
    return unless replies.exists? # unlike first_unread_for we don't care about the post
    viewed_at = last_read(user) || board.last_read(user)
    return unless viewed_at
    reply = replies.where('created_at <= ?', viewed_at).ordered.last
    @last_seen = reply
  end

  def recent_characters_for(user, count, multi_replies_params: nil)
    # fetch the (count) most recent non-nil character_ids for user in post, including those being added by multi-replies
    recent_ids = []
    if multi_replies_params
      recent_ids = multi_replies_params.reverse.pluck(:character_id).compact_blank.uniq.take(count).map(&:to_i)
      count -= recent_ids.length
    end

    if count > 0
      recent_ids += replies.where(user_id: user.id)
        .where.not(character_id: nil)
        .where.not(character_id: recent_ids)
        .limit(count)
        .group('character_id')
        .select('DISTINCT character_id, MAX(created_at)')
        .order(Arel.sql('MAX(created_at) desc'))
        .pluck(:character_id)
    end

    # add the post's character_id to the last one if it's not over the limit
    recent_ids << character_id if character_id.present? && user_id == user.id && recent_ids.length < count && recent_ids.exclude?(character_id)

    # fetch the relevant characters and sort by their index in the recent list
    Character.where(id: recent_ids).includes(:default_icon).sort_by do |x|
      recent_ids.index(x.id)
    end
  end

  def hide_warnings_for(user)
    view_for(user).update(warnings_hidden: true)
  end

  def show_warnings_for?(user)
    return false if user.hide_warnings
    !view_for(user).try(:warnings_hidden)
  end

  def last_updated
    edited_at
  end

  def read_time_for(viewing_replies)
    return self.edited_at if viewing_replies.empty?

    most_recent = viewing_replies.max_by(&:reply_order)
    most_recent_id = replies.select(:id).ordered.last.id
    return most_recent.created_at unless most_recent.id == most_recent_id # not on last page
    return most_recent.updated_at if most_recent.updated_at > edited_at

    # testing for case where the post was changed in status more recently than the last reply
    audits_exist = audits.where('created_at > ?', most_recent.created_at).where(action: 'update')
    audits_exist = audits_exist.where("(audited_changes -> 'status' ->> 1)::integer = ?", Post.statuses[:complete])
    return most_recent.updated_at unless audits_exist.exists?
    self.edited_at
  end

  def metadata_editable_by?(user)
    return false unless user
    return false if user.read_only?
    return true if user == self.user
    return true if user.has_permission?(:edit_posts)
    author_ids.include?(user.id)
  end

  def taggable_by?(user)
    return false unless user
    return false if complete? || abandoned?
    return false unless user.writes_in?(board)
    return false if user.read_only?
    return true unless authors_locked?
    author_ids.include?(user.id)
  end

  def total_word_count
    word_count + reply_word_count_sum(replies)
  end

  def word_count_for(user)
    sum = user_id == user.id ? word_count : 0
    sum + reply_word_count_sum(replies.where(user_id: user.id))
  end

  # only returns for authors who have written in the post (it's zero for authors who have not joined)
  def author_word_counts
    joined_authors.map { |author| [author.deleted? ? '(deleted user)' : author.username, word_count_for(author)] }.sort_by { |a| -a[1] }
  end

  def character_appearance_counts
    reply_counts = replies.joins(:character).group(:character_id).count
    reply_counts[character_id] = reply_counts[character_id].to_i + 1
    Character.where(id: reply_counts.keys).map { |c| [c, reply_counts[c.id]] }.sort_by { |a| -a[1] }
  end

  def has_content_warnings?
    return read_attribute(:has_content_warnings) if has_attribute?(:has_content_warnings)
    content_warnings.exists?
  end

  # set by lists that load counts for a page of posts in one query
  attr_writer :reply_count

  def reply_count
    return @reply_count if defined?(@reply_count) && !@reply_count.nil?
    return read_attribute(:reply_count) if has_attribute?(:reply_count)
    replies.count
  end

  def last_user_deleted?
    return read_attribute(:last_user_deleted) if has_attribute?(:last_user_deleted)
    last_user.deleted?
  end

  def user_joined(user)
    ApplicationJob.queue_after_commit { NotifyFollowersOfNewPostJob.perform_later(self.id, user.id) }
  end

  def prev_post(user)
    adjacent_posts_for(user) { |relation| relation.reverse_order.find_by('section_order < ?', self.section_order) }
  end

  def next_post(user)
    adjacent_posts_for(user) { |relation| relation.find_by('section_order > ?', self.section_order) }
  end

  private

  # Sums the word counts of the given replies, falling back to computing the
  # count on the fly for any replies whose word_count column hasn't been cached
  # yet (e.g. before the backfill has run). A raw SQL SUM would silently treat
  # those uncached (NULL) rows as zero.
  def reply_word_count_sum(scope)
    cached = scope.where.not(word_count: nil).sum(:word_count)
    uncached = scope.where(word_count: nil).sum(&:computed_word_count)
    cached + uncached
  end

  # A post in a section is always on an ordered board (the board has a section), so checking section_id first
  # skips the board_sections lookup. An unsectioned post has neighbours only on an ordered board without sections.
  def adjacent_posts_for(user)
    return unless section_id.present? || (board.ordered? && board.board_sections.empty?)
    yield Post.where(board_id: self.board_id, section_id: self.section_id).visible_to(user).ordered_in_section
  end

  def valid_board
    return unless board_id.present?
    return unless new_record? || board_id_changed?
    return if board.open_to?(user)
    errors.add(:board, "is invalid – you must be able to write in it")
  end

  def valid_board_section
    return unless section.present?
    return if section.board_id == board_id
    errors.add(:section, "must be in the post's board")
  end

  def set_last_user
    self.last_user = user
  end

  # timestamps start existing between before_save and before_create/update
  def set_timestamps
    return if skip_edited
    self.edited_at = self.updated_at
    return if skip_tagged
    return if replies.exists? && (!status_changed? || !complete?)
    self.tagged_at = self.updated_at
  end

  def skip_edited
    @skip_edited || (changed_attributes.keys - NON_EDITED_ATTRS).empty?
  end

  def skip_tagged
    (changed_attributes.keys - NON_TAGGED_ATTRS - NON_EDITED_ATTRS).empty?
  end

  def ordered_attributes
    [:section_id, :board_id]
  end

  def build_initial_flat_post
    build_flat_post
    true
  end

  def reset_warnings(_warning)
    Post::View.where(post_id: id).update_all(warnings_hidden: false) # rubocop:disable Rails/SkipsModelValidations
  end

  def notify_followers
    return if is_import
    ApplicationJob.queue_after_commit { NotifyFollowersOfNewPostJob.perform_later(self.id, user_id) }
  end

  def invalidate_caches
    return unless saved_change_to_authors_locked?
    Post::Author.clear_cache_for(authors)
  end
end
