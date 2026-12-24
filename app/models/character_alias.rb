# frozen_string_literal: true
class CharacterAlias < ApplicationRecord
  belongs_to :character, optional: false
  has_many :reply_drafts, dependent: :nullify

  validates :name, presence: true, length: { maximum: 255 }

  after_destroy :clear_alias_ids
  after_commit :update_flat_posts, on: [:update, :destroy]

  scope :ordered, -> { order(Arel.sql('lower(name) asc'), created_at: :asc, id: :asc) }

  def as_json(_options={})
    { id: id, name: name }
  end

  private

  def clear_alias_ids
    UpdateModelJob.perform_later(Reply.to_s, { character_alias_id: id }, { character_alias_id: nil }, audited_user_id)
    UpdateModelJob.perform_later(Post.to_s, { character_alias_id: id }, { character_alias_id: nil }, audited_user_id)
  end

  def update_flat_posts
    # character_id is there for its index: character_alias_id has none, so alone it reads every reply
    reply_ids = Reply.where(character_id: character_id, character_alias_id: id).select(:post_id).distinct.pluck(:post_id)
    post_ids = (Post.where(character_alias_id: id).pluck(:id) + reply_ids).uniq
    post_ids.each { |id| GenerateFlatPostJob.enqueue_bulk(id) }
  end
end
