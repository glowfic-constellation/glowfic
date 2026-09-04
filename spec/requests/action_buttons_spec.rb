# Forms with several actions tell the controller which button was pressed by its
# commit value. The labels are translated, so the values must stay in English.
RSpec.describe 'Multi-action buttons' do
  let(:user) { create(:user, password: known_test_password, locale: 'es') }

  before(:each) { login(user) }

  def commit_values
    response.parsed_body.css('button[name="commit"]').pluck('value')
  end

  it 'submits fixed values from the notifications page' do
    create(:notification, user: user)
    get '/notifications'
    expect(commit_values).to include('Mark Read', 'Mark Unread', 'Delete')
  end

  it 'submits fixed values from the inbox' do
    create(:message, recipient: user)
    get '/messages'
    expect(commit_values).to include('Mark Read', 'Mark Unread', 'Delete')
  end

  it 'submits fixed values from the unread page' do
    create(:post)
    get '/posts/unread'
    expect(commit_values).to include('Mark Read', 'Hide from Unread')
  end

  it 'submits fixed values from replies owed' do
    owed = create(:post, user: user)
    create(:reply, post: owed)
    get '/posts/owed'
    expect(commit_values).to include('Remove from Replies Owed')
  end
end
