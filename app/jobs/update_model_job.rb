# frozen_string_literal: true
# used to do bulk updates of a single model (e.g. Post)
# when there are potentially too many objects to be updated,
# slow callbacks, or similar complications such that performing
# the updates synchronously in the API is undesirable.

class UpdateModelJob < ApplicationJob
  queue_as :default

  LOCK_EXPIRY_SECONDS = 30 * 60

  # Jobs that move the same character, alias or icon (replace A→B racing a delete of A or B) must not run at the same
  # time, or posts and replies can end up pointing at a deleted record or at a mix of old and new values (#773). Each
  # job locks every *_id value in its where and its new attributes; a job that can't take them all re-enqueues itself.
  # With the single worker in the Procfile this never waits.
  def perform(klass, where_vals, new_attrs, user_id=0)
    keys = self.class.lock_keys(where_vals, new_attrs)
    token = SecureRandom.hex(8)
    unless self.class.acquire_locks(keys, token)
      sleep 1 # another job holds one of the records: don't spin through the queue while it finishes
      self.class.perform_later(klass, where_vals, new_attrs, user_id)
      return
    end

    begin
      perform_update(klass, where_vals, new_attrs, user_id)
    ensure
      self.class.release_locks(keys, token)
    end
  end

  def self.lock_keys(where_vals, new_attrs)
    pairs = where_vals.to_h.merge(new_attrs.to_h) { |_key, old, new| [old, new] }
    pairs.flat_map do |column, values|
      next [] unless column.to_s.end_with?('_id')
      Array(values).compact.map { |value| "lock.update_model.#{column}.#{value}" }
    end.uniq.sort
  end

  def self.acquire_locks(keys, token)
    acquired = []
    keys.each do |key|
      unless $redis.set(key, token, ex: LOCK_EXPIRY_SECONDS, nx: true)
        release_locks(acquired, token)
        return false
      end
      acquired << key
    end
    true
  end

  def self.release_locks(keys, token)
    keys.each { |key| $redis.del(key) if $redis.get(key) == token }
  end

  def perform_update(klass, where_vals, new_attrs, user_id)
    # hopefully only necessary for the migration when old jobs won't yet have ID sent
    if user_id == 0
      UpdateModelJob.notify_exception(ArgumentError, klass, where_vals, new_attrs)
      update_records(klass, where_vals, new_attrs)
      return
    end

    # keeping this update for now even if no user is found because we don't yet know if we missed anything
    unless (user = User.find_by(id: user_id))
      UpdateModelJob.notify_exception(ActiveRecord::RecordNotFound, klass, where_vals, new_attrs, user_id)
      update_records(klass, where_vals, new_attrs)
      return
    end

    Audited.audit_class.as_user(user) do
      update_records(klass, where_vals, new_attrs)
    end
  end

  def update_records(klass, where_vals, new_attrs)
    klass.constantize.where(where_vals).find_each do |model|
      model.update!(new_attrs)
    end
  end
end
