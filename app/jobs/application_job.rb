# frozen_string_literal: true
require 'resque/errors'
class ApplicationJob < ActiveJob::Base
  around_perform :retry_on_term
  around_perform :notify_exception # rescue_from doesn't catch Exceptions in jobs

  def retry_on_term
    yield
  rescue Resque::TermException, Resque::DirtyExit
    Rails.logger.error("Performing #{self.class} was terminated. Retrying...")
    retry_job
  end

  def notify_exception
    yield
  rescue Exception => e # rubocop:disable Lint/RescueException
    self.class.notify_exception(e, *arguments)
    raise e
  end

  # For jobs that saving a record queues but that the record doesn't depend on (its emails, its flat post). Waits until
  # the record is committed, so the job can't run before it can see the record, and only reports it when Redis is down
  # or full, so that the record is still saved.
  def self.queue_after_commit
    ActiveRecord.after_all_transactions_commit do
      yield
    rescue Redis::BaseError => e
      Rails.logger.error("Could not queue a job after saving: #{e.class} #{e.message}")
      ExceptionNotifier.notify_exception(e)
    end
  end

  def self.notify_exception(exception, *args)
    Rails.logger.error("Received #{exception}, job #{self.name} failed with #{args}")
    ExceptionNotifier.notify_exception(exception, data: { job: self.name, args: args })
  end
end
