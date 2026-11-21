# Step 1 of 4 for faster reply search (see lib/tasks/reply_search.rake for the full rollout order).
# Adds a nullable tsvector column (instant, no table rewrite) and a trigger that keeps it current for new and
# edited replies, ignoring accents. Existing rows stay NULL until `rake replies:backfill_content_tsv` has run.
class AddContentTsvToReplies < ActiveRecord::Migration[8.1]
  TRIGGER_SQL = <<~SQL.squish.freeze
    CREATE OR REPLACE FUNCTION replies_content_tsv_update() RETURNS trigger AS $$
    BEGIN
      NEW.content_tsv := to_tsvector('english'::regconfig, unaccent(COALESCE(NEW.content, '')));
      RETURN NEW;
    END
    $$ LANGUAGE plpgsql;
    DROP TRIGGER IF EXISTS replies_content_tsv_trigger ON replies;
    CREATE TRIGGER replies_content_tsv_trigger BEFORE INSERT OR UPDATE OF content ON replies
      FOR EACH ROW EXECUTE FUNCTION replies_content_tsv_update();
  SQL

  def up
    enable_extension 'unaccent' # lets search match without accents (café / cafe); the stored vector is built from unaccent(content)
    add_column :replies, :content_tsv, :tsvector
    execute TRIGGER_SQL
  end

  def down
    execute "DROP TRIGGER IF EXISTS replies_content_tsv_trigger ON replies; DROP FUNCTION IF EXISTS replies_content_tsv_update();"
    remove_column :replies, :content_tsv
  end
end
