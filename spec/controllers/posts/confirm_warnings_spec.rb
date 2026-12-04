RSpec.describe PostsController, 'GET warnings (no JavaScript)' do
  render_views
  let(:warn_post) { create(:post) }

  it "shows a form that posts the dismissal" do
    get :confirm_warnings, params: { id: warn_post.id, page: 2 }
    expect(response).to have_http_status(200)
    expect(response.headers['X-Robots-Tag']).to eq('noindex')
    expect(response.body).to include(%(action="#{warnings_post_path(warn_post, page: 2)}")).and include('method="post"')
    expect(session[:ignore_warnings]).to be_nil
  end

  it "requires permission" do
    warn_post.update!(privacy: :private)
    get :confirm_warnings, params: { id: warn_post.id }
    expect(response).to redirect_to(continuities_url)
  end
end
