# Step 3 of 4 for faster reply search (see lib/tasks/reply_search.rake). Run only after
# `rake replies:backfill_content_tsv` has finished: rows with a NULL content_tsv would be missing from the index.
class AddGinIndexOnRepliesContentTsv < ActiveRecord::Migration[8.1]
  disable_ddl_transaction! # CREATE INDEX CONCURRENTLY can't run in a transaction

  def up
    unfilled = select_value("SELECT EXISTS (SELECT 1 FROM replies WHERE content_tsv IS NULL)")
    raise "replies.content_tsv is still NULL for some replies: run rake replies:backfill_content_tsv first" if unfilled

    add_index :replies, :content_tsv, using: :gin, algorithm: :concurrently, name: 'idx_fts_reply_content_tsv'
  end

  def down
    remove_index :replies, name: 'idx_fts_reply_content_tsv', algorithm: :concurrently
  end
end
