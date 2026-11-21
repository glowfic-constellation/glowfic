require Rails.root.join('db', 'migrate', '20261128000001_add_content_tsv_to_replies')

RSpec.describe Reply, '.search' do
  before(:each) { ActiveRecord::Base.connection.execute(AddContentTsvToReplies::TRIGGER_SQL) }

  it "finds the same replies with and without REPLY_SEARCH_TSVECTOR" do
    match = create(:reply, content: 'a seagull flew by')
    create(:reply, content: 'a penguin walked')

    expect(Reply.search('seagull').to_a).to eq([match])
    expect(Reply.search('seagull').to_sql).not_to include('content_tsv')

    stub_const('ENV', ENV.to_h.merge('REPLY_SEARCH_TSVECTOR' => '1'))
    expect(Reply.search('seagull').to_a).to eq([match])
    expect(Reply.search('seagull').to_sql).to include('content_tsv')
    expect(Reply.search('seagull').with_pg_search_highlight.first.pg_search_highlight).to include('seagull')
  end

  it "uses the same column for the newest-first search" do
    older = create(:reply, content: 'a seagull at dawn', created_at: 2.days.ago)
    newer = create(:reply, content: 'a seagull at dusk', created_at: 1.day.ago)
    expect(Reply.search_newest_first('seagull').to_sql).not_to include('content_tsv')

    stub_const('ENV', ENV.to_h.merge('REPLY_SEARCH_TSVECTOR' => '1'))
    expect(Reply.search_newest_first('seagull').to_sql).to include('content_tsv')
    expect(Reply.search_newest_first('seagull').to_a).to eq([newer, older])
  end

  it "ignores accents only when searching the stored column" do
    match = create(:reply, content: 'a café on the corner')
    stub_const('ENV', ENV.to_h.merge('REPLY_SEARCH_TSVECTOR' => '1'))
    expect(Reply.search('cafe').to_a).to eq([match])
    expect(Reply.search('café').to_a).to eq([match])
  end
end
