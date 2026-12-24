# frozen_string_literal: true
namespace :replies do
  desc "Re-render stored replies, newest first, saving those whose HTML changes. " \
       "BACKFILL_SLEEP sets the pause between batches, START_ID resumes from a printed id."
  task backfill_rendered_content: :environment do
    pause = ENV.fetch('BACKFILL_SLEEP', '0.2').to_f
    scope = Reply.select(:id, :post_id, :content, :editor_mode, :rendered_content, :rendered_content_version)
    scope = scope.where(id: ..ENV['START_ID'].to_i) if ENV['START_ID'].present?

    done = changed = 0
    scope.in_batches(of: 500, order: :desc, load: true) do |batch|
      batch.each do |reply|
        html = Reply.render_content(reply.content, reply.editor_mode)
        next if reply.current_rendered_content == html

        # matching the content skips replies edited since the batch loaded: saving already rendered those
        unedited = Reply.where(id: reply.id, content: reply.content, editor_mode: reply.editor_mode)
        updated = unedited.update_all( # rubocop:disable Rails/SkipsModelValidations
          rendered_content: html,
          rendered_content_version: Reply::RENDER_VERSION,
        )
        next if updated.zero?

        changed += 1
        GenerateFlatPostJob.enqueue_bulk(reply.post_id) if reply.rendered_content != html
      end
      done += batch.size
      puts "  #{done} checked, #{changed} changed, down to id #{batch.last.id}" if (done % 10_000).zero?
      sleep pause
    end
    puts "Done: #{done} checked, #{changed} changed."
  end
end
