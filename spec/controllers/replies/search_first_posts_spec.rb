RSpec.describe RepliesController, 'GET search including first posts' do
  let(:board) { create(:board) }
  let!(:post) { create(:post, board: board, subject: 'thread', content: 'a seagull on the first post') }
  let!(:reply) { Timecop.freeze(1.minute.from_now) { create(:reply, post: post, content: 'a seagull in a reply') } }

  before(:each) { create(:post, content: 'nothing to see') }

  it "returns matching first posts as well as replies" do
    get :search, params: { commit: true, subj_content: 'seagull' }
    expect(assigns(:search_results)).to match_array([post, reply])
    expect(assigns(:search_results).total_entries).to eq(2)
  end

  it "sorts them together" do
    get :search, params: { commit: true, subj_content: 'seagull', sort: 'created_old' }
    expect(assigns(:search_results).to_a).to eq([post, reply])
    get :search, params: { commit: true, subj_content: 'seagull', sort: 'created_new' }
    expect(assigns(:search_results).to_a).to eq([reply, post])
  end

  it "paginates across both" do
    get :search, params: { commit: true, subj_content: 'seagull', sort: 'created_old', page: 2 }
    expect(assigns(:search_results).to_a).to be_empty.or eq([])
    expect(assigns(:search_results).total_entries).to eq(2)
  end

  it "applies the post's visibility" do
    post.update!(privacy: :private)
    get :search, params: { commit: true, subj_content: 'seagull' }
    expect(assigns(:search_results)).to be_empty
  end

  it "applies the author, continuity and post filters to first posts" do
    get :search, params: { commit: true, subj_content: 'seagull', author_id: post.user_id }
    expect(assigns(:search_results)).to include(post)
    get :search, params: { commit: true, subj_content: 'seagull', author_id: reply.user_id }
    expect(assigns(:search_results)).to eq([reply])
    get :search, params: { commit: true, subj_content: 'seagull', board_id: create(:board).id }
    expect(assigns(:search_results)).to be_empty
    get :search, params: { commit: true, subj_content: 'seagull', post_id: post.id }
    expect(assigns(:search_results)).to match_array([post, reply])
  end

  it "requires quoted phrases in first posts too" do
    get :search, params: { commit: true, subj_content: '"first post"' }
    expect(assigns(:search_results)).to eq([post])
  end

  it "leaves searches without content to replies only" do
    get :search, params: { commit: true, author_id: post.user_id }
    expect(assigns(:search_results).to_a).to all(be_a(Reply))
  end

  context "with views" do
    render_views

    it "links a first post to the post and labels it" do
      get :search, params: { commit: true, subj_content: 'seagull' }
      expect(response).to have_http_status(200)
      expect(response.body).to include(post_path(post)).and include('(first post)').and include(reply_path(reply, anchor: "reply-#{reply.id}"))
    end
  end
end
