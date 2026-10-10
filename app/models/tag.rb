# frozen_string_literal: true
class Tag < ApplicationRecord
  belongs_to :user, optional: false
  has_many :user_tags, dependent: :destroy, inverse_of: :tag
  has_many :users, through: :user_tags, dependent: :destroy
  has_many :post_tags, dependent: :destroy, inverse_of: :tag
  has_many :posts, through: :post_tags, dependent: :destroy
  has_many :character_tags, dependent: :destroy, inverse_of: :tag
  has_many :characters, through: :character_tags, dependent: :destroy
  has_many :gallery_tags, dependent: :destroy, inverse_of: :tag
  has_many :galleries, through: :gallery_tags, dependent: :destroy

  TYPES = %w(Setting Label ContentWarning GalleryGroup)

  validates :name, :type, presence: true
  validates :name, uniqueness: { scope: :type }

  scope :ordered_by_type, -> { order(type: :desc, name: :asc) }

  scope :ordered_by_name, -> { order(name: :asc) }

  scope :ordered_by_id, -> { order(id: :asc) }

  scope :ordered_by_user_tag, -> { order('user_tags.id ASC') }

  scope :ordered_by_char_tag, -> { order('character_tags.id ASC') }

  scope :ordered_by_gallery_tag, -> { order('gallery_tags.id ASC') }

  scope :ordered_by_post_tag, -> { order('post_tags.id ASC') }

  scope :ordered_by_tag_tag, -> { order('tag_tags.id ASC') }

  scope :with_character_counts, -> {
    select("(SELECT COUNT(DISTINCT character_tags.character_id) FROM character_tags WHERE character_tags.tag_id = tags.id) AS character_count")
  }

  def editable_by?(user)
    return false unless user
    return true if deletable_by?(user)
    return true if user.has_permission?(:edit_tags)
    return false if user.read_only?
    return false unless is_a?(Setting)
    !owned?
  end

  def deletable_by?(user)
    return false unless user
    return true if user.has_permission?(:delete_tags)
    user.id == user_id
  end

  def as_json(options={})
    tag_json = { id: self.id, text: self.name }
    return tag_json unless options[:include].present? && options[:include].include?(:gallery_ids)

    g_tags = gallery_tags.joins(:gallery)
    g_tags = g_tags.where(galleries: { user_id: options[:user_id] }) if options[:user_id].present?
    tag_json[:gallery_ids] = g_tags.pluck(:gallery_id).sort
    tag_json
  end

  def id_for_select
    return id if persisted? # id present on unpersisted records when associated record is invalid
    "_#{name}"
  end

  def user_count
    return read_attribute(:user_count) if has_attribute?(:user_count)
    users.count
  end

  def post_count
    return read_attribute(:post_count) if has_attribute?(:post_count)
    posts.count
  end

  def character_count
    return read_attribute(:character_count) if has_attribute?(:character_count)
    characters.count
  end

  # Posts listed under this tag. A spoiler tagging must not disclose its post
  # through the tag, so it is left out.
  def unspoilered_posts
    posts.where(post_tags: { spoiler: false })
  end

  def merge_with(other_tag)
    transaction do
      absorb_taggings_from(other_tag)
      other_tag.destroy
    end
  end

  private

  # Drops rows that would collide with a tagging self already has.
  def absorb_taggings_from(other_tag)
    # rubocop:disable Rails/SkipsModelValidations
    UserTag.where(tag_id: other_tag.id).where(user_id: user_tags.select(:user_id).distinct.pluck(:user_id)).delete_all
    UserTag.where(tag_id: other_tag.id).update_all(tag_id: self.id)
    PostTag.where(tag_id: other_tag.id).where(post_id: post_tags.select(:post_id).distinct.pluck(:post_id)).delete_all
    PostTag.where(tag_id: other_tag.id).update_all(tag_id: self.id)
    CharacterTag.where(tag_id: other_tag.id).where(character_id: character_tags.select(:character_id).distinct.pluck(:character_id)).delete_all
    CharacterTag.where(tag_id: other_tag.id).update_all(tag_id: self.id)
    GalleryTag.where(tag_id: other_tag.id).where(gallery_id: gallery_tags.select(:gallery_id).distinct.pluck(:gallery_id)).delete_all
    GalleryTag.where(tag_id: other_tag.id).update_all(tag_id: self.id)
    Tag::MetaTag.where(tag_id: other_tag.id, tagged_id: self.id).delete_all
    Tag::MetaTag.where(tag_id: self.id, tagged_id: other_tag.id).delete_all
    Tag::MetaTag.where(tag_id: other_tag.id).update_all(tag_id: self.id)
    Tag::MetaTag.where(tagged_id: other_tag.id).update_all(tagged_id: self.id)
    # rubocop:enable Rails/SkipsModelValidations
  end
end
