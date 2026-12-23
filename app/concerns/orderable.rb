# frozen_string_literal: true
module Orderable
  extend ActiveSupport::Concern

  class_methods do
    # Serializes changes to the order of the given groups (hashes of ordered_attributes to values) until the
    # transaction ends, so e.g. two concurrent creates don't both count the same existing items and pick the same order.
    # Locks are taken in a consistent order so that moving items between two groups concurrently can't deadlock.
    def lock_ordering(*groups)
      keys = groups.map { |group| "#{table_name}:#{group.sort_by { |k, _| k.to_s }.map { |k, v| "#{k}=#{v}" }.join(',')}" }
      keys.uniq.sort.each do |key|
        connection.execute("SELECT pg_advisory_xact_lock(hashtext(#{connection.quote(key)}))")
      end
    end
  end

  included do
    before_save :autofill_order
    after_save :reorder_others_after
    before_destroy :lock_own_ordering
    after_destroy :reorder_others_before

    scope :ordered_manually, -> { order(:section_order) } unless respond_to?(:ordered_manually)

    def order
      section_order
    end

    def order=(val)
      self.section_order = val
    end

    private

    def reorder_others(is_after)
      return unless destroyed? || order_change?(is_after)

      # Posts and BoardSections are ordered conditional on their board; all indexes are ordered
      if has_attribute?(:board_id)
        board_checking_id = is_after ? board_id_before_last_save : board_id_was
        board_checking = Board.find_by(id: board_checking_id) || board
        return unless board_checking.ordered?
      end

      other_where = ordered_attributes.index_with { |atr| is_after ? attribute_before_last_save(atr) : attribute_was(atr) }
      self.class.lock_ordering(other_where)
      close_order_gaps(self.class.where(other_where))
    end

    # Not a save per item: a long post has thousands of replies after the deleted one, and saving them runs their
    # callbacks, which mark the replies as updated and the post as having a new tag. Items that move by the same
    # amount are updated together, so closing one gap is one query.
    def close_order_gaps(items)
      in_order = items.order(order_column, :id).pluck(:id, order_column).each_with_index
      moved = in_order.reject { |(_id, order), index| order == index }
      moved.group_by { |(_id, order), index| index - order.to_i }.each do |shift, group|
        ids = group.map { |(id, _order), _index| id }
        items.where(id: ids).update_counters(order_column => shift) # rubocop:disable Rails/SkipsModelValidations
      end
    end

    def order_column
      :section_order
    end

    def reorder_others_after
      return if previously_new_record? # there's no group it left
      reorder_others(true)
    end

    def reorder_others_before
      reorder_others(false)
    end

    # Deleting locks the row, so lock the ordering first, as reordering does. Otherwise the two could deadlock.
    def lock_own_ordering
      self.class.lock_ordering(ordered_attributes.index_with { |atr| attribute_was(atr) })
    end

    def autofill_order
      return unless new_record? || order_change?(false)
      return if new_record? && self.order.present?
      groups = [ordered_attributes.index_with { |a| self[a] }]
      groups << ordered_attributes.index_with { |a| attribute_was(a) } unless new_record? # the group it's leaving
      self.class.lock_ordering(*groups)
      self.order = ordered_items.count
    end

    def order_change?(is_after)
      return false if new_record? # otherwise we will reorder on create
      ordered_attributes.any? do |atr|
        is_after ? saved_change_to_attribute?(atr) : attribute_changed?(atr)
      end
    end

    def ordered_items
      where_attr = ordered_attributes.index_with { |a| self[a] }
      self.class.where(where_attr)
    end
  end
end
