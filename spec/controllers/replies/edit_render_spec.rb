RSpec.describe RepliesController, 'GET edit (rendered)' do
  render_views

  # Controller specs stub templates by default; this compiles and renders the reply edit form and editor partial.
  it "renders the edit form for your reply" do
    user = create(:user)
    char = create(:character, user: user, name: 'renderchar')
    reply = create(:reply, user: user, character: char)
    login_as(user)

    get :edit, params: { id: reply.id }

    expect(response).to have_http_status(200)
    expect(response.body).to include('post-editor')
    expect(response.body).to include('renderchar')
  end

  it "offers a minor edit only on the post's last reply" do
    user = create(:user)
    post = create(:post, user: user)
    older = create(:reply, post: post, user: user)
    last = create(:reply, post: post, user: user)
    login_as(user)

    get :edit, params: { id: older.id }
    expect(response.body).not_to include('Minor edit')

    get :edit, params: { id: last.id }
    expect(response.body).to include('Minor edit')
  end
end
