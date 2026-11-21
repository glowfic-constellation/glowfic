# frozen_string_literal: true
# Rollout of the stored tsvector for reply search (reply search ranking re-tokenises every matching reply, which
# times out for very common words). Run in this order, each step after the previous one is deployed/finished:
#   1. deploy + `rake db:migrate`: adds replies.content_tsv and the trigger that keeps it current (instant).
#   2. `rake replies:backfill_content_tsv` (this file): fills the column for existing replies, in batches, resumable.
#   3. deploy + `rake db:migrate`: builds the GIN index on content_tsv concurrently (no write lock).
#   4. set REPLY_SEARCH_TSVECTOR=1 (config var): search starts using the column; unset it to go back at once.
#   5. later: deploy the migration that drops the old expression index idx_fts_reply_content.
namespace :replies do
  desc "Backfill replies.content_tsv, in id ranges, newest first. BACKFILL_SLEEP sets the pause between batches (default 0.2s)."
  task backfill_content_tsv: :environment do
    pause = ENV.fetch('BACKFILL_SLEEP', '0.2').to_f
    batch = ENV.fetch('BACKFILL_BATCH', '1000').to_i
    scope = Reply.where(content_tsv: nil)
    total = scope.count
    puts "Backfilling content_tsv for #{total} replies"

    done = 0
    scope.in_batches(of: batch, order: :desc) do |ids|
      # same expression as the trigger; only rows still NULL are touched, so the task can be re-run
      done += ids.where(content_tsv: nil).update_all("content_tsv = to_tsvector('english'::regconfig, unaccent(COALESCE(content, '')))") # rubocop:disable Rails/SkipsModelValidations
      puts "  #{done} / #{total}" if (done % 50_000) < batch
      sleep pause
    end
    puts "Done: #{done} rows."
  end
end
