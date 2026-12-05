# frozen_string_literal: true
class User < ApplicationRecord
  include Blockable
  include Presentable
  include Permissible

  MIN_USERNAME_LEN = 3
  MAX_USERNAME_LEN = 80
  MIN_PASSWORD_LEN = 6
  WRAPPED_LEGACY_PREFIX = 'wrapped$' # see #wrap_legacy_hash!
  CURRENT_TOS_VERSION = 20181109
  RESERVED_NAMES = ['(deleted user)', 'Glowfic Constellation']

  attr_accessor :password, :password_confirmation
  attr_writer :validate_password

  has_many :icons
  has_many :characters
  has_many :galleries
  has_many :character_groups
  has_many :templates
  has_many :sent_messages, class_name: 'Message', foreign_key: 'sender_id', inverse_of: :sender
  has_many :messages, foreign_key: 'recipient_id', inverse_of: :recipient
  has_many :notifications, inverse_of: :user
  has_many :password_resets
  has_many :favorites
  has_many :favoriteds, as: :favorite, class_name: 'Favorite', inverse_of: :favorite
  has_many :posts
  has_many :replies
  has_many :indexes
  has_many :news
  has_one :report_view
  has_many :oauth_applications, class_name: 'Doorkeeper::Application', as: :owner, inverse_of: :owner
  belongs_to :avatar, class_name: 'Icon', inverse_of: :user, optional: true
  belongs_to :active_character, class_name: 'Character', inverse_of: :user, optional: true

  has_many :user_tags, inverse_of: :user, dependent: :destroy
  has_many :content_warnings, -> { ordered_by_user_tag }, through: :user_tags, source: :content_warning, dependent: :destroy

  has_many :bookmarks, inverse_of: :user, dependent: :destroy
  has_many :bookmarked_replies, through: :bookmarks, source: :reply, dependent: :destroy
  has_many :bookmarked_posts, -> { ordered }, through: :bookmarks, source: :post, dependent: :destroy

  validates :crypted, presence: true
  validates :email,
    presence: { on: :create },
    uniqueness: { allow_blank: true }
  validates :username,
    presence: true,
    uniqueness: true,
    length: { in: MIN_USERNAME_LEN..MAX_USERNAME_LEN, allow_blank: true }
  validates :password,
    length: { minimum: MIN_PASSWORD_LEN, if: :validate_password? },
    confirmation: { if: :validate_password? }
  validates :moiety, format: { with: /\A([0-9A-F]{3}){0,2}\z/i }, length: { maximum: 255 }
  validates :moiety_name, length: { maximum: 255 }
  validates :profile_editor_mode, inclusion: { in: Writable::EDITOR_MODES }, allow_nil: true
  # only checked on change so users with an invalid stored value can still save other settings
  # the privacy new posts start with; same values as a post's privacy (Concealable)
  enum :default_privacy, Concealable::PRIVACY_VALUES, prefix: true

  validates :default_editor, inclusion: { in: Writable::EDITOR_MODES }, allow_nil: true, if: :default_editor_changed?
  validates :password, :password_confirmation, presence: { if: :validate_password? }
  validate :username_not_reserved

  before_validation :hash_password, :strip_spaces
  after_update :update_flat_posts
  after_save :clear_password

  scope :ordered, -> { order(username: :asc) }
  scope :active, -> { where(deleted: false) }
  scope :full, -> { where.not(role_id: Permissible::READONLY).or(where(role_id: nil)) }

  nilify_blanks

  # New and re-hashed passwords are bcrypt hashes in `crypted`. Older accounts hold a salted SHA1 hash there, or,
  # once `rake users:wrap_legacy_hashes` has run, that SHA1 hash wrapped in bcrypt; either is replaced by a plain
  # bcrypt hash at their next login (see Authentication#upgrade_password_hash).
  def authenticate(password)
    return bcrypt_matches?(password) if bcrypt_hash?
    return wrapped_legacy_matches?(password) if wrapped_legacy_hash?
    return crypted == legacy_salted_sha1(password) if salt_uuid.present?
    crypted == legacy_username_salted_sha1(password)
  end

  def bcrypt_hash?
    crypted.to_s.start_with?('$2')
  end

  def wrapped_legacy_hash?
    crypted.to_s.start_with?(WRAPPED_LEGACY_PREFIX)
  end

  # Wraps a legacy SHA1 hash in bcrypt, which needs only the stored hash, not the password, so a leaked database no
  # longer gives fast-to-crack SHA1 hashes. Returns whether it changed anything.
  def wrap_legacy_hash!
    return false if bcrypt_hash? || wrapped_legacy_hash? || crypted.blank?
    update_columns(crypted: WRAPPED_LEGACY_PREFIX + BCrypt::Password.create(crypted)) # rubocop:disable Rails/SkipsModelValidations
  end

  def gon_attributes
    {
      username: username,
      active_character_id: active_character_id,
      avatar: avatar.try(:as_json),
    }
  end

  def writes_in?(continuity)
    continuity.open_to?(self)
  end

  def galleryless_icons
    icons.where(has_gallery: false).ordered
  end

  def default_view
    super || 'icon'
  end

  def layout_darkmode?
    return false unless layout
    layout.include?('dark')
  end

  def archive
    User.transaction do
      self.update!(email_notifications: false, deleted: true, favorite_notifications: false)
      Setting.where(user_id: self.id).where(owned: true).find_each do |setting|
        setting.update!(owned: false)
      end
      Block.where(blocking_user: self).or(Block.where(blocked_user: self)).destroy_all
    end
  end

  def visible_posts
    Rails.cache.fetch(PostViewer.cache_string_for(self.id), expires_in: 1.month) do
      PostViewer.where(user: self).pluck(:post_id)
    end
  end

  def blocked_posts
    blocked_or_hidden_posts('blocked') do
      blocks = Block.where(blocked_user_id: self.id)
      [blocks.where(hide_me: :posts).pluck(:blocking_user_id), blocks.where(hide_me: :all).pluck(:blocking_user_id)]
    end
  end

  def hidden_posts
    blocked_or_hidden_posts('hidden') do
      blocks = Block.where(blocking_user_id: self.id)
      [blocks.where(hide_them: :posts).pluck(:blocked_user_id), blocks.where(hide_them: :all).pluck(:blocked_user_id)]
    end
  end

  private

  def strip_spaces
    self.username = self.username.strip if self.username.present?
  end

  def hash_password
    return unless password.present?
    # bcrypt does NOT use this salt: BCrypt::Password.create generates its own random salt and stores it
    # inside the hash string in `crypted`. salt_uuid only salted the legacy SHA1 hash; we keep setting it
    # because ApplicationController#show_password_warning logs out any user whose salt_uuid is nil.
    self.salt_uuid ||= SecureRandom.uuid
    self.crypted = BCrypt::Password.create(password)
  end

  def bcrypt_matches?(unencrypted)
    BCrypt::Password.new(crypted) == unencrypted
  rescue BCrypt::Errors::InvalidHash
    false
  end

  def wrapped_legacy_matches?(unencrypted)
    legacy = salt_uuid.present? ? legacy_salted_sha1(unencrypted) : legacy_username_salted_sha1(unencrypted)
    BCrypt::Password.new(crypted.delete_prefix(WRAPPED_LEGACY_PREFIX)) == legacy
  rescue BCrypt::Errors::InvalidHash
    false
  end

  # Legacy hash (17 rounds of SHA1 with the per-user salt_uuid), only used to verify and upgrade old passwords
  def legacy_salted_sha1(unencrypted)
    crypted = "Adding #{salt_uuid} to #{unencrypted}"
    17.times { crypted = Digest::SHA1.hexdigest(crypted) }
    crypted
  end

  # Older legacy hash, salted with a constant plus the username
  def legacy_username_salted_sha1(unencrypted)
    crypted = "Adding #{old_salt} to #{unencrypted}"
    17.times { crypted = Digest::SHA1.hexdigest(crypted) }
    crypted
  end

  def old_salt
    "1d0e9f00dc7#{username.to_s.downcase}dda7264ec524b051e434f4dda9ecfef8891004efe56fbff6a0"
  end

  def clear_password
    self.password = nil
    self.password_confirmation = nil
  end

  def validate_password?
    !!@validate_password
  end

  def username_not_reserved
    return unless self.username.present?
    return unless RESERVED_NAMES.include?(self.username)
    errors.add(:username, 'is invalid')
  end

  # the block yields [user ids whose posts are hidden, user ids hidden entirely]; it only runs when the cache misses
  def blocked_or_hidden_posts(keyword)
    Rails.cache.fetch(Block.cache_string_for(self.id, keyword), expires_in: 1.month) do
      post_user_ids, full_user_ids = yield
      all_user_ids = (post_user_ids + full_user_ids).uniq
      post_ids = Post.unscoped.where(
        authors_locked: true,
        id: Post::Author.where(user_id: all_user_ids).select(:post_id),
      ).pluck(:id)
      if keyword == 'blocked'
        post_ids -= Post::Author.where(user_id: self.id).pluck(:post_id)
      else
        full_ids = Post::Author.where(user_id: full_user_ids).pluck(:post_id)
        full_ids -= Post::Author.where(user_id: self.id).pluck(:post_id)
        post_ids += full_ids
        post_ids.uniq!
      end
      post_ids
    end
  end

  def update_flat_posts
    return unless saved_change_to_username? || saved_change_to_deleted?
    post_ids = Post::Author.where(user_id: id).pluck(:post_id)
    post_ids.each { |id| GenerateFlatPostJob.enqueue_bulk(id) }
  end
end
