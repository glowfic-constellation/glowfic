# frozen_string_literal: true
module Writable
  extend ActiveSupport::Concern

  EDITOR_MODES = ['html', 'rtf', 'md'].freeze

  # Returns the mode if it is a valid editor mode, otherwise nil
  def self.editor_mode_or_nil(mode)
    mode if EDITOR_MODES.include?(mode)
  end

  included do
    include PgSearch::Model

    # Each uses its table's full-text index on content (idx_fts_reply_content, idx_fts_post_content)
    content_search = { against: %i(content), using: { tsearch: { dictionary: "english", highlight: { MaxFragments: 10 } } } }
    pg_search_scope(:search_content, **content_search)

    # Same match, but newest first instead of by ts_rank. Ranking has to re-tokenise every matching reply, which for
    # very common words takes longer than the statement timeout.
    pg_search_scope(:search_content_newest_first, ranked_by: "#{table_name}.created_at", **content_search)

    belongs_to :character, optional: true
    belongs_to :icon, optional: true
    belongs_to :user, optional: false
    belongs_to :character_alias, optional: true

    accepts_nested_attributes_for :character

    # The fields #url, #keyword, #name, #screenname, #username and #user_deleted? read when present, joined in so
    # displaying a post or a page of replies doesn't load each one's icon, character, alias and user separately.
    scope :with_display_attributes, -> {
      select(
        <<~SQL.squish,
          #{table_name}.*, characters.name, characters.screenname, icons.keyword, icons.url,
          users.username, users.deleted AS user_deleted, character_aliases.name AS alias
        SQL
      ).joins(:user).left_outer_joins(:character, :icon, :character_alias)
    }

    validate :character_ownership, :icon_ownership
    # Edit forms submit a nil editor_mode back as a blank hidden field
    normalizes :editor_mode, with: ->(mode) { mode.presence }
    validates :editor_mode, inclusion: { in: EDITOR_MODES }, allow_nil: true

    def has_icons?
      return user.avatar_id? unless character
      return true if character.default_icon
      return false unless character.galleries.present?
      character.icons.exists?
    end

    def editable_by?(editor)
      return false unless editor
      return false if editor.read_only?
      return true if editor.id == user_id
      editor.has_permission?(:edit_replies)
    end

    def deletable_by?(editor)
      return false unless editor
      return false if editor.read_only?
      return true if editor.id == user_id
      editor.has_permission?(:delete_replies)
    end

    def word_count
      if has_attribute?(:word_count) && !read_attribute(:word_count).nil? # rubocop:disable Style/IfUnlessModifier
        return read_attribute(:word_count)
      end
      computed_word_count
    end

    def computed_word_count
      return 0 if content.nil?
      Rails::Html::FullSanitizer.new.sanitize(content).split.size
    end

    def url
      return read_attribute(:url) if has_attribute?(:url)
      icon.try(:url)
    end

    def keyword
      return read_attribute(:keyword) if has_attribute?(:keyword)
      icon.try(:keyword)
    end

    def name
      return character_name unless character_alias_id.present?
      return read_attribute(:alias) if has_attribute?(:alias)
      character_alias.try(:name)
    end

    def character_name
      return read_attribute(:name) if has_attribute?(:name)
      character.try(:name)
    end

    def screenname
      return read_attribute(:screenname) if has_attribute?(:screenname)
      character.try(:screenname)
    end

    def username
      return '(deleted user)' if user_deleted?
      return read_attribute(:username) if has_attribute?(:username)
      user.username
    end

    def user_deleted?
      return read_attribute(:user_deleted) if has_attribute?(:user_deleted)
      user.deleted?
    end

    private

    def character_ownership
      return true unless character_id_changed?
      return true unless character
      return true if character.user_id == user_id
      errors.add(:character, "must be yours")
    end

    def icon_ownership
      return true unless icon_id_changed?
      return true unless icon
      return true if icon.user_id == user_id
      errors.add(:icon, "must be yours")
    end
  end
end
