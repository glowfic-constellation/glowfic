RSpec.describe PostsController, 'GET search' do
  context "no search" do
    it "works logged out" do
      get :search
      expect(response).to have_http_status(200)
      expect(assigns(:page_title)).to eq('Search Posts')
      expect(assigns(:search_results)).to be_nil
    end

    it "works logged in" do
      login
      get :search
      expect(response).to have_http_status(200)
      expect(assigns(:page_title)).to eq('Search Posts')
      expect(assigns(:search_results)).to be_nil
    end

    it "works for reader account" do
      login_as(create(:reader_user))
      get :search
      expect(response).to have_http_status(200)
    end
  end

  context "searching" do
    let(:controller_action) { "search" }
    let(:params) { { commit: true } }
    let(:assign_variable) { :search_results }

    it "finds all when no arguments given" do
      create_list(:post, 4)
      get :search, params: { commit: true }
      expect(assigns(:search_results)).to match_array(Post.all)
    end

    it "records which filters were used, not their values, on the New Relic transaction" do
      allow(NewRelic::Agent).to receive(:add_custom_attributes)
      expect(NewRelic::Agent).to receive(:add_custom_attributes).with(search_filters: 'board_id,subject', search_page: 1)
      board = create(:board)

      get :search, params: { commit: true, board_id: board.id, subject: 'a title', completed: '' }
    end

    it "filters by continuity" do
      board = create(:board)
      posts = create_list(:post, 2, board: board)
      create(:post)
      get :search, params: { commit: true, board_id: board.id }
      expect(assigns(:search_results)).to match_array(posts)
    end

    it "excludes a single continuity" do
      board = create(:board)
      excluded_board = create(:board)
      post = create(:post, board: board)
      create(:post, board: excluded_board)
      get :search, params: { commit: true, exclude_board_ids: [excluded_board.id] }
      expect(assigns(:search_results)).to match_array([post])
    end

    it "excludes multiple continuities" do
      board = create(:board)
      excluded1 = create(:board)
      excluded2 = create(:board)
      post = create(:post, board: board)
      create(:post, board: excluded1)
      create(:post, board: excluded2)
      get :search, params: { commit: true, exclude_board_ids: [excluded1.id, excluded2.id] }
      expect(assigns(:search_results)).to match_array([post])
    end

    it "combines board_id and exclude_board_ids filters" do
      board = create(:board)
      excluded_board = create(:board)
      other_board = create(:board)
      post = create(:post, board: board)
      create(:post, board: excluded_board)
      create(:post, board: other_board)
      get :search, params: { commit: true, board_id: board.id, exclude_board_ids: [excluded_board.id] }
      expect(assigns(:search_results)).to match_array([post])
    end

    it "handles empty exclude list" do
      posts = create_list(:post, 2)
      get :search, params: { commit: true, exclude_board_ids: [] }
      expect(assigns(:search_results)).to match_array(posts)
    end

    it "filters by setting" do
      setting = create(:setting)
      post = create(:post, settings: [setting])
      create(:post)
      get :search, params: { commit: true, setting_id: setting.id }
      expect(assigns(:search_results)).to match_array([post])
    end

    context "filters by subject" do
      let!(:post1) { create(:post, subject: 'contains stars') }
      let!(:post2) { create(:post, subject: 'contains Stars') }

      before(:each) { create(:post, subject: 'unrelated') }

      it "successfully" do
        get :search, params: { commit: true, subject: 'stars' }
        expect(assigns(:search_results)).to match_array([post1, post2])
      end

      it "acronym" do
        post3 = create(:post, subject: 'Case starlight')
        get :search, params: { commit: true, subject: 'cs', abbrev: true }
        expect(assigns(:search_results)).to match_array([post1, post2, post3])
      end

      it "requires a full-text word match by default" do
        create(:post, subject: 'Starship')
        get :search, params: { commit: true, subject: 'stars' }
        expect(assigns(:search_results)).to match_array([post1, post2])
        expect(assigns(:pruned_words)).to be_nil
      end

      it "exact match" do
        create(:post, subject: 'stars contains')
        get :search, params: { commit: true, subject: 'contains stars', exact: true }
        expect(assigns(:search_results)).to match_array([post1, post2])
      end

      it "ignores surrounding whitespace" do
        get :search, params: { commit: true, subject: "  stars \n" }
        expect(assigns(:search_results)).to match_array([post1, post2])
      end

      it "ignores surrounding whitespace in exact mode" do
        get :search, params: { commit: true, subject: 'contains stars ', exact: true }
        expect(assigns(:search_results)).to match_array([post1, post2])
      end

      it "ignores surrounding whitespace in acronym mode" do
        get :search, params: { commit: true, subject: ' cs ', abbrev: true }
        expect(assigns(:search_results)).to match_array([post1, post2])
      end
    end

    context "with stop words" do
      it "names the stop words it ignored" do
        post = create(:post, subject: 'the stars above')
        get :search, params: { commit: true, subject: 'the stars' }
        expect(assigns(:search_results)).to match_array([post])
        expect(assigns(:pruned_words)).to eq(['the'])
        expect(assigns(:all_pruned)).to be_nil
      end

      it "falls back to matching the whole subject when every word is a stop word, ignoring quotes" do
        post = create(:post, subject: 'What we can do')
        create(:post, subject: 'unrelated')
        get :search, params: { commit: true, subject: '"can do"' }
        expect(assigns(:all_pruned)).to be(true)
        expect(assigns(:pruned_words)).to eq(['can', 'do'])
        expect(assigns(:search_results)).to be_empty # the fallback matches the subject text as typed, quotes included

        get :search, params: { commit: true, subject: 'can do' }
        expect(assigns(:search_results)).to match_array([post])
      end
    end

    it "does not mix up subject with content" do
      create(:post, subject: 'unrelated', content: 'contains stars')
      get :search, params: { commit: true, subject: 'stars' }
      expect(assigns(:search_results)).to be_empty
    end

    it "restricts to visible posts" do
      create(:post, subject: 'contains stars', privacy: :private)
      post = create(:post, subject: 'visible contains stars')
      get :search, params: { commit: true, subject: 'stars' }
      expect(assigns(:search_results)).to match_array([post])
    end

    context "filters by authors" do
      let(:author1) { create(:user) }
      let(:author2) { create(:user) }
      let!(:post1) { create(:post, user: author1) } # a1 only, post only
      let!(:post2) { create(:post) } # a2 only, reply only
      let!(:post3) { create(:post, user: author1) } # both authors, a1 post only
      let!(:post4) { create(:post) } # both authors, replies only

      before(:each) do
        create(:post)
        create(:reply, post: post2, user: author2)
        create(:reply, post: post3, user: author2)
        create(:reply, post: post4, user: author1)
        create(:reply, post: post4, user: author2)
      end

      it "one author" do
        get :search, params: { commit: true, author_id: [author1.id] }
        expect(assigns(:search_results)).to match_array([post1, post3, post4])
      end

      it "multiple authors" do
        get :search, params: { commit: true, author_id: [author1.id, author2.id] }
        expect(assigns(:search_results)).to match_array([post3, post4])
      end
    end

    it "filters by characters" do
      create(:reply, with_character: true)
      reply = create(:reply, with_character: true)
      post = create(:post, character: reply.character, user: reply.user)
      get :search, params: { commit: true, character_id: reply.character_id }
      expect(assigns(:search_results)).to match_array([reply.post, post])
    end

    it "filters by completed" do
      create(:post)
      post = create(:post, status: :complete)
      get :search, params: { commit: true, completed: true }
      expect(assigns(:search_results)).to match_array(post)
    end

    it "sorts posts by tagged_at" do
      posts = create_list(:post, 4)
      create(:reply, post: posts[2])
      create(:reply, post: posts[1])
      get :search, params: { commit: true }
      expect(assigns(:search_results)).to eq([posts[1], posts[2], posts[3], posts[0]])
    end

    context "when logged out" do
      it_behaves_like "logged out post list"
    end

    context "when logged in" do
      it_behaves_like "logged in post list"
    end

    context "with hide_from_all" do
      let(:viewer) { create(:user) }
      let(:ignored_board) { create(:board) }
      let!(:ignored_post) { create(:post) }
      let!(:ignored_board_post) { create(:post, board: ignored_board) }
      let!(:normal_post) { create(:post) }

      before(:each) do
        login_as(viewer)
        ignored_post.ignore(viewer)
        ignored_board.ignore(viewer)
      end

      it "does not hide ignored posts when hide_from_all is disabled" do
        get :search, params: { commit: true }
        expect(assigns(:search_results).map(&:id)).to match_array([ignored_post.id, ignored_board_post.id, normal_post.id])
      end

      it "hides ignored posts when checkbox is checked with hide_from_all enabled" do
        viewer.update!(hide_from_all: true)
        get :search, params: { commit: true, hide_ignored: '1' }
        expect(assigns(:search_results).map(&:id)).to eq([normal_post.id])
      end

      it "shows ignored posts when checkbox is unchecked with hide_from_all enabled" do
        viewer.update!(hide_from_all: true)
        get :search, params: { commit: true } # no hide_ignored param = unchecked
        expect(assigns(:search_results).map(&:id)).to match_array([ignored_post.id, ignored_board_post.id, normal_post.id])
      end
    end
  end
end
