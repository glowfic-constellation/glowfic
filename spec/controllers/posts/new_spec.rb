RSpec.describe PostsController, 'GET new' do
  let(:user) { create(:user) }

  it "requires login" do
    get :new
    expect(response).to redirect_to(root_url)
    expect(flash[:error]).to eq("You must be logged in to view that page.")
  end

  it "requires full account" do
    login_as(create(:reader_user))
    get :new
    expect(response).to redirect_to(posts_path)
    expect(flash[:error]).to eq("You do not have permission to create posts.")
  end

  it "ignores an invalid default editor" do
    user.update_columns(default_editor: 'txt') # rubocop:disable Rails/SkipsModelValidations
    login_as(user)
    get :new
    expect(assigns(:post).editor_mode).to be_nil
  end

  it "sets relevant fields" do
    char1 = create(:character, user: user, name: 'alphafirst')
    user.update!(active_character: char1)
    user.reload
    login_as(user)

    char2 = create(:character, user: user, name: 'alphasecond')
    char3 = create(:template_character, user: user)
    expect(controller).to receive(:editor_setup).and_call_original
    expect(controller).to receive(:setup_layout_gon).and_call_original

    get :new

    expect(response).to have_http_status(200)
    expect(assigns(:post)).to be_new_record
    expect(assigns(:post).character).to eq(char1)
    expect(assigns(:post).authors_locked).to eq(true)

    # editor_setup:
    expect(assigns(:javascripts)).to include('posts/editor')
    expect(controller.gon.editor_user[:username]).to eq(user.username)

    # templates
    templates = assigns(:templates)
    expect(templates.length).to eq(2)
    template_chars = templates.first
    expect(template_chars).to eq(char3.template)
    templateless = templates.last
    expect(templateless.name).to eq('Templateless')
    expect(templateless.plucked_characters).to eq([[char1.id, char1.name], [char2.id, char2.name]])
  end

  context "with views rendered" do
    render_views

    # Controller specs stub out templates by default, so a template that fails to compile (e.g. a Haml parser
    # regression, as with prism 2.x on the writable editor partial) is otherwise never caught.
    it "renders the editor with a character selected" do
      char = create(:character, user: user, name: 'renderchar')
      user.update!(active_character: char)
      login_as(user.reload)

      get :new

      expect(response).to have_http_status(200)
      expect(response.body).to include('post-character')
      expect(response.body).to include('renderchar')
    end

    it "renders the editor without a character" do
      login_as(user)
      get :new
      expect(response).to have_http_status(200)
      expect(response.body).to include('post-editor')
    end
  end

  it "respects user values" do
    user.update!(default_editor: 'md', default_privacy: :full_accounts)
    user.reload
    login_as(user)

    get :new

    expect(assigns(:post)).to be_new_record
    expect(assigns(:post)).to be_privacy_full_accounts
    expect(assigns(:post).editor_mode).to eq('md')
  end

  context "import" do
    before(:each) { login_as(user) }

    it "requires import permission" do
      get :new, params: { view: :import }
      expect(response).to redirect_to(new_post_path)
      expect(flash[:error]).to eq('You do not have access to this feature.')
    end

    it "works for power user" do
      user.update!(role_id: Permissible::POWER_USER)
      get :new, params: { view: :import }
      expect(response).to have_http_status(200)
    end
  end

  context "authors" do
    before(:each) do
      login_as(user)
      create(:user)
    end

    it "defaults authors to be the current user in open boards" do
      board = create(:board, authors_locked: false)
      get :new, params: { board_id: board.id }
      expect(assigns(:post).board).to eq(board)
      expect(assigns(:author_ids)).to eq([])
    end

    it "defaults authors to be board authors in closed boards" do
      coauthor = create(:user)
      board = create(:board, creator: user, writers: [coauthor])
      get :new, params: { board_id: board.id }
      expect(assigns(:post).board).to eq(board)
      expect(assigns(:author_ids)).to match_array([coauthor.id])
    end

    it "defaults authors to be current user in closed megacontinuities" do
      board = create(:board, authors_locked: true, mega: true)
      get :new, params: { board_id: board.id }
      expect(assigns(:post).board).to eq(board)
      expect(assigns(:author_ids)).to eq([])
    end
  end
end
