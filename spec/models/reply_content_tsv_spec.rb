require Rails.root.join('db', 'migrate', '20261128000001_add_content_tsv_to_replies')

RSpec.describe Reply, '#content_tsv' do
  # The trigger is not part of db/schema.rb, so create it here (the test transaction rolls the DDL back).
  before(:each) { ActiveRecord::Base.connection.execute(AddContentTsvToReplies::TRIGGER_SQL) }

  def tsv(reply)
    ActiveRecord::Base.connection.select_value("SELECT content_tsv::text FROM replies WHERE id = #{reply.id.to_i}")
  end

  it "is filled when a reply is created" do
    reply = create(:reply, content: 'Seagulls are flying')
    expect(tsv(reply)).to include("'seagul'").and include("'fli'")
  end

  it "ignores accents, so a search without them matches" do
    reply = create(:reply, content: 'Café au lait')
    expect(tsv(reply)).to include("'cafe'")
  end

  it "is refreshed when the content changes" do
    reply = create(:reply, content: 'seagull')
    reply.update!(content: 'penguin')
    expect(tsv(reply)).to include("'penguin'")
    expect(tsv(reply)).not_to include("'seagul'")
  end

  describe "backfill task" do
    before(:each) do
      Rails.application.load_tasks unless Rake::Task.task_defined?('replies:backfill_content_tsv')
      Rake::Task['replies:backfill_content_tsv'].reenable
      stub_const('ENV', ENV.to_h.merge('BACKFILL_SLEEP' => '0', 'BACKFILL_BATCH' => '2'))
    end

    it "fills only replies without a value, in batches" do
      replies = create_list(:reply, 5, content: 'seagull')
      Reply.where(id: replies.map(&:id)).update_all(content_tsv: nil) # rubocop:disable Rails/SkipsModelValidations
      untouched = replies.first
      Reply.where(id: untouched.id).update_all("content_tsv = to_tsvector('simple', 'sentinel')") # rubocop:disable Rails/SkipsModelValidations

      expect { Rake::Task['replies:backfill_content_tsv'].invoke }.to output(/Done: 4 rows/).to_stdout

      expect(replies.drop(1).map { |r| tsv(r) }).to all(include("'seagul'"))
      expect(tsv(untouched)).to include("'sentinel'")
    end
  end
end
