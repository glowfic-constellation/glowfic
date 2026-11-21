# frozen_string_literal: true
class Reply < ApplicationRecord
  include Presentable
  include Writable
  include PgSearch::Model

  # define this scope here or Orderable will redefine it
  scope :ordered, -> { order(reply_order: :asc) }
  scope :ordered_manually, -> { ordered }
  include Orderable

  belongs_to :post, inverse_of: :replies, optional: false
  validate :author_can_write_in_post, on: :create
  audited associated_with: :post, except: [:reply_order, :word_count, :rendered_content, :rendered_content_version], update_with_comment_only: false

  has_many :bookmarks, inverse_of: :reply, dependent: :destroy
  has_many :bookmarking_users, -> { ordered }, through: :bookmarks, source: :user, dependent: :destroy

  before_save :cache_word_count, if: :content_changed?
  before_save :cache_rendered_content, if: :rendered_content_stale?
  after_create :notify_other_authors, :destroy_draft, :update_active_char, :set_last_reply, :update_post, :update_post_authors
  after_update :update_post
  after_destroy :set_previous_reply_to_last, :remove_post_author, :update_flat_post
  after_save :update_flat_post

  attr_accessor :skip_notify, :skip_post_update, :is_import, :skip_regenerate

  # Options shared by both search scopes. Once REPLY_SEARCH_TSVECTOR is set, they search the stored content_tsv column
  # (and its GIN index) instead of tokenising every reply on the fly. Only set it after the content_tsv backfill and index
  # migrations have run (see lib/tasks/reply_search.rake); unset it to go back to the old expression index immediately.
  def self.content_search_options(query)
    tsearch = { dictionary: "english", highlight: { MaxFragments: 10 } }
    options = { query: query, against: %i(content), using: { tsearch: tsearch } }
    if ENV['REPLY_SEARCH_TSVECTOR'].present?
      tsearch[:tsvector_column] = 'content_tsv'
      # content_tsv is built from unaccent(content), so this path can ignore accents; the old expression index cannot
      options[:ignoring] = :accents
    end
    options
  end

  pg_search_scope(:search, ->(query) { content_search_options(query) })

  # Same match as :search, but newest replies first instead of by ts_rank. Ranking has to re-tokenise every
  # matching reply, which for very common words takes longer than the statement timeout.
  pg_search_scope(:search_newest_first, ->(query) { content_search_options(query).merge(ranked_by: "replies.created_at") })

  scope :visible_to, ->(user) { where(post_id: Post.visible_to(user).select(:id)) }
  scope :bookmark_visible_to, ->(bookmark_owner, viewing_user) { where(bookmarks: bookmark_owner.bookmarks.visible_to(viewing_user)) }

  def post_page(per=25)
    per_page = per > 0 ? per : post.replies.count
    index = post.replies.where('reply_order < ?', self.reply_order).count
    (index / per_page) + 1
  end

  def last_updated
    updated_at
  end

  def order
    reply_order
  end

  def order=(val)
    self.reply_order = val
  end

  def assign_default_icon(user)
    if character_id.nil?
      self.icon_id = user.avatar_id
    else
      self.icon_id = character.default_icon&.id
    end
  end

  # Bump when the sanitizer or Markdown rules change, so stored HTML is re-rendered.
  RENDER_VERSION = 1

  # Sanitized HTML for display, or nil when it has to be rendered from content.
  def current_rendered_content
    return if rendered_content.nil? || rendered_content_stale?
    rendered_content
  end

  def self.render_content(content, editor_mode)
    ApplicationController.helpers.sanitize_written_content(content.to_s, editor_mode)
  end

  private

  def rendered_content_stale?
    rendered_content_version != RENDER_VERSION || content_changed? || editor_mode_changed?
  end

  def cache_rendered_content
    self.rendered_content = Reply.render_content(content, editor_mode)
    self.rendered_content_version = RENDER_VERSION
  end

  def cache_word_count
    self.word_count = computed_word_count
  end

  def set_last_reply
    return if skip_post_update
    post.last_user = user
    post.last_reply = self
  end

  def update_post
    return if post.last_reply_id != id || skip_post_update
    return if (saved_changes.keys - Post::NON_TAGGED_ATTRS - ['updated_at']).empty?
    post.tagged_at = updated_at
    post.status = :active if post.on_hiatus?
    post.save
  end

  def update_active_char
    return if is_import
    user.update(active_character: character)
  end

  def destroy_subsequent_replies
    Reply.where('reply_order >= ?', reply_order).where(post: post).ordered.reverse_order.destroy_all
  end

  def set_previous_reply_to_last
    return if post.last_reply_id != id || skip_post_update
    # return unless needs to update last reply (this is destroyed, this is the last reply)
    post.last_reply = previous_reply
    post.last_user = (previous_reply || post).user
    post.tagged_at = (previous_reply || post).last_updated
    post.save
  end

  def destroy_draft
    return if is_import
    ReplyDraft.draft_for(post_id, user_id).try(:destroy)
  end

  def notify_other_authors
    return if skip_notify
    return if (previous_reply || post).user_id == user_id
    post.tagging_authors.each do |author|
      next if author.id == user_id
      next unless author.email.present?
      next unless author.email_notifications?
      UserMailer.post_has_new_reply(author.id, self.id).deliver_later
    end
  end

  def previous_reply
    return @prev if defined?(@prev)

    @prev = post.replies.find_by(reply_order: reply_order - 1)
  end

  def author_can_write_in_post
    return unless post&.id && user
    errors.add(:user, "#{user.username} is not a valid continuity author for #{post.board.name}") unless user.writes_in?(post.board)
    return unless post.authors_locked?
    errors.add(:user, "#{user.username} cannot write in this post") unless post.author_for(user)&.can_reply
  end

  def update_flat_post
    return if skip_regenerate
    GenerateFlatPostJob.enqueue(post_id)
  end

  def update_post_authors
    post_author = post.author_for(user)
    return if post_author&.joined?

    if post_author
      post_author.update!(joined: true, joined_at: created_at)
    else
      post.post_authors.create!(user_id: user_id, joined: true, joined_at: created_at)
    end

    return if is_import
    post.user_joined(user)
  end

  def remove_post_author
    return if post.user_id == user_id
    return if post.replies.where(user: user).exists?

    # assume that if the post is author locked,
    # the user joined too early / is backtracking / etc
    # and should be unmarked as joined rather than
    # joined the wrong post outright and should be removed
    post_author = post.author_for(user)
    if post.authors_locked?
      post_author.update(joined: false)
    else
      post_author.destroy
    end
  end

  def ordered_attributes
    [:post_id]
  end
end
