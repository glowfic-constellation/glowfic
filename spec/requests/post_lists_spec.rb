# Every page that lists threads marks them the same way: a bold title for a thread the reader has never opened,
# and an unread icon for one that has changed since they last read it.
RSpec.describe "Read and unread marks in thread lists" do
  let(:author) { create(:user) }
  let(:board) { create(:board, creator: author) }
  let(:template) { create(:template, user: author) }
  let(:character) { create(:character, user: author, template: template) }
  let(:icon) { create(:icon, user: author) }
  let(:setting) { create(:setting) }
  let(:unopened) { create_thread('Never opened') }
  let(:updated) { create_thread('Changed since read') }
  let(:read) { create_thread('Fully read') }
  let(:threads) { [unopened, updated, read] }
  let(:marks) { { 'Never opened' => [:bold], 'Changed since read' => [:unread_icon], 'Fully read' => [] } }
  let(:reader) { login }

  before(:each) do
    threads
    updated.mark_read(reader, at_time: 1.hour.ago)
    read.mark_read(reader, at_time: 1.minute.from_now)
  end

  def create_thread(subject)
    create(:post, subject: subject, user: author, board: board, character: character, icon: icon, settings: [setting])
  end

  def marks_on(path)
    get path
    expect(response).to have_http_status(200)
    cells = response.parsed_body.css('td.post-subject')
    cells.to_h do |cell|
      marks = []
      marks << :bold if cell.at_css('b')
      marks << :unread_icon if cell.at_css('img[alt="First Unread"]')
      marks << :read_icon if cell.at_css('img[alt="Jump To End"]')
      [cell.at_css("a[href^='/posts/']:not(:has(img))").text, marks]
    end
  end

  it "marks threads on Recently Updated" do
    expect(marks_on('/posts')).to eq(marks)
  end

  it "marks threads on Unread" do
    expect(marks_on('/posts/unread')).to eq(marks.except('Fully read'))
  end

  it "marks threads on Replies Owed, with an icon for every thread" do
    threads.each { |thread| create(:post_author, user: reader, post: thread) }
    expect(marks_on('/posts/owed')).to eq(
      'Never opened' => [:bold, :unread_icon], 'Changed since read' => [:unread_icon], 'Fully read' => [:read_icon],
    )
  end

  it "marks threads on Hidden" do
    threads.each { |thread| thread.ignore(reader) }
    expect(marks_on('/posts/hidden')).to eq(marks)
  end

  it "marks threads in search results" do
    expect(marks_on("/posts/search?commit=Search&board_id=#{board.id}")).to eq(marks)
  end

  it "marks threads on Favorites" do
    create(:favorite, user: reader, favorite: board)
    expect(marks_on('/favorites')).to eq(marks)
  end

  it "marks threads on Notifications" do
    threads.each { |thread| create(:notification, user: reader, post: thread) }
    expect(marks_on('/notifications')).to eq(marks)
  end

  it "marks threads outside a continuity's sections" do
    expect(marks_on("/boards/#{board.id}")).to eq(marks)
  end

  it "marks threads in a continuity's sections" do
    section = create(:board_section, board: board)
    threads.each { |thread| thread.update!(section: section) }
    expect(marks_on("/boards/#{board.id}")).to eq(marks)
    expect(marks_on("/board_sections/#{section.id}")).to eq(marks)
  end

  it "marks threads outside an index's sections" do
    index = create(:index)
    threads.each { |thread| create(:index_post, index: index, post: thread) }
    expect(marks_on("/indexes/#{index.id}")).to eq(marks)
  end

  it "marks threads in an index's sections" do
    section = create(:index_section)
    threads.each { |thread| create(:index_post, index: section.index, index_section: section, post: thread) }
    expect(marks_on("/indexes/#{section.index_id}")).to eq(marks)
    expect(marks_on("/index_sections/#{section.id}")).to eq(marks)
  end

  it "marks threads on a user's page" do
    expect(marks_on("/users/#{author.id}")).to eq(marks)
  end

  it "marks threads on a character's page" do
    expect(marks_on("/characters/#{character.id}?view=posts")).to eq(marks)
  end

  it "marks threads on a template's page" do
    expect(marks_on("/templates/#{template.id}")).to eq(marks)
  end

  it "marks threads on an icon's page" do
    expect(marks_on("/icons/#{icon.id}?view=posts")).to eq(marks)
  end

  it "marks threads on a tag's page" do
    expect(marks_on("/tags/#{setting.id}?view=posts")).to eq(marks)
  end

  it "marks threads on the daily report" do
    expect(marks_on('/reports/daily')).to eq(marks)
  end

  it "marks threads on the monthly report" do
    last_month = 1.month.ago.beginning_of_month + 5.days
    threads.each { |thread| thread.update_columns(tagged_at: last_month) } # rubocop:disable Rails/SkipsModelValidations
    Post::View.find_by!(post: updated, user: reader).update!(read_at: last_month - 1.hour)
    expect(marks_on('/reports/monthly')).to eq(marks)
  end
end
