RSpec.describe PostsController, 'GET show' do
  let(:post) { create(:post) }
  let(:user) { create(:user) }

  it "does not require login" do
    get :show, params: { id: post.id }
    expect(response).to have_http_status(200)
    expect(assigns(:javascripts)).to include('posts/show')
  end

  it "works for reader account" do
    login_as(create(:reader_user))
    get :show, params: { id: post.id }
    expect(response).to have_http_status(200)
  end

  it "calculates OpenGraph meta" do
    user = create(:user, username: 'example user')
    board = create(:board, name: 'board')
    post = create(:post, subject: 'title', user: user, board: board)
    get :show, params: { id: post.id }

    meta_og = assigns(:meta_og)
    expect(meta_og[:url]).to eq(post_url(post))
    expect(meta_og[:title]).to eq('title · board')
    expect(meta_og[:description]).to eq('(example user – page 1 of 1)')
  end

  it "requires permission" do
    post = create(:post, privacy: :private)
    get :show, params: { id: post.id }
    expect(response).to redirect_to(continuities_url)
    expect(flash[:error]).to eq("You do not have permission to view this post.")
  end

  it "works with login" do
    login
    get :show, params: { id: post.id }
    expect(response).to have_http_status(200)
    expect(assigns(:javascripts)).to include('posts/show')
  end

  context "marks read" do
    before(:each) { login_as(user) }

    it "successfully"

    it "multiple times" do
      get :show, params: { id: post.id }

      last_read = post.reload.last_read(user)
      expect(last_read).not_to be_nil

      Timecop.freeze(last_read + 1.second) do
        reply = create(:reply, post: post)
        expect(reply.created_at).not_to be_the_same_time_as(last_read)
        get :show, params: { id: post.id }
        cur_read = post.reload.last_read(user)
        expect(last_read).not_to be_the_same_time_as(cur_read)
        expect(last_read.to_i).to be < cur_read.to_i
      end
    end

    it "even if post is ignored" do
      post.ignore(user)
      expect(post.reload.first_unread_for(user)).to eq(post)

      get :show, params: { id: post.id }

      expect(post.reload.first_unread_for(user)).to be_nil
      last_read = post.last_read(user)

      Timecop.freeze(last_read + 1.second) do
        reply = create(:reply, post: post)
        expect(post.reload.first_unread_for(user)).to eq(reply)
        get :show, params: { id: post.id }
        expect(post.reload.first_unread_for(user)).to be_nil
      end
    end
  end

  context "invalid pages" do
    it "handles invalid pages" do
      get :show, params: { id: post.id, page: 'invalid' }
      expect(flash[:error]).to eq('Page not recognized, defaulting to page 1.')
      expect(assigns(:page)).to eq(1)
      expect(response).to have_http_status(200)
      expect(response).to render_template(:show)
    end

    it "handles invalid unread page when logged out" do
      get :show, params: { id: post.id, page: 'unread' }
      expect(flash[:error]).to eq("You must be logged in to view unread posts.")
      expect(assigns(:page)).to eq(1)
      expect(response).to have_http_status(200)
      expect(response).to render_template(:show)
    end

    it "handles pages outside range" do
      create_list(:reply, 5, post: post)
      get :show, params: { id: post.id, per_page: 1, page: 10 }
      expect(response).to redirect_to(post_url(post, page: 5, per_page: 1))
    end
  end

  context "with an invalid per_page" do
    it "falls back to the default for zero and negative values" do
      create_list(:reply, 3, post: post)
      ['-5', '-1', '0'].each do |per_page|
        get :show, params: { id: post.id, per_page: per_page }
        expect(response).to have_http_status(200)
        expect(assigns(:replies).per_page).to eq(25)
      end
    end

    it "falls back to the default for a negative per_page saved on the user" do
      user = create(:user, per_page: -1)
      login_as(user)
      get :show, params: { id: post.id }
      expect(response).to have_http_status(200)
      expect(assigns(:replies).per_page).to eq(25)
    end
  end

  context "with malformed paging params" do
    it "does not error on array or oversized values" do
      create_list(:reply, 3, post: post)
      [{ page: ['1'] }, { page: '99999999999999999999' }, { per_page: ['5'] }, { at_id: ['1'] }].each do |extra|
        get :show, params: { id: post.id }.merge(extra)
        expect(response.status).to be < 500
      end
    end
  end

  context "handles page=last" do
    it "with replies" do
      create_list(:reply, 5, post: post)
      get :show, params: { id: post.id, per_page: 1, page: 'last' }
      expect(assigns(:page)).to eq(5)
      expect(response).to have_http_status(200)
      expect(response).to render_template(:show)
    end

    it "with no replies" do
      get :show, params: { id: post.id, page: 'last' }
      expect(assigns(:page)).to eq(1)
      expect(response).to have_http_status(200)
      expect(response).to render_template(:show)
    end
  end

  it "calculates audits" do
    Reply.auditing_enabled = true
    Post.auditing_enabled = true

    replies = Audited.audit_class.as_user(post.user) do
      create_list(:reply, 6, post: post, user: post.user)
    end

    Audited.audit_class.as_user(post.user) do
      replies[1].touch # rubocop:disable Rails/SkipsModelValidations
      replies[3].update!(character: create(:character, user: post.user))
      replies[2].update!(content: 'new content')
      1.upto(5) { |i| replies[4].update!(content: 'message' + i.to_s) }
    end
    Audited.audit_class.as_user(create(:mod_user)) do
      replies[5].update!(content: 'new content')
    end

    counts = replies.map(&:id).zip([1, 1, 2, 2, 6, 2]).to_h
    counts[:post] = 1

    get :show, params: { id: post.id }
    expect(assigns(:audits)).to eq(counts)
    Reply.auditing_enabled = false
    Post.auditing_enabled = false
  end

  context "with render_views" do
    let!(:post) { create(:post, with_icon: true, with_character: true) }
    let!(:reply) { create(:reply, post: post, with_icon: true, with_character: true) }

    render_views

    it "says where hiding the post hides it from" do
      user = create(:user)
      login_as(user)
      get :show, params: { id: post.id }
      expect(response.body).to include('Hide from Unread')

      user.update!(hide_from_all: true)
      get :show, params: { id: post.id }
      expect(response.body).to match(/^\s*Hide\s*$/)
      expect(response.body).not_to include('Hide from Unread')
    end

    it "renders HAML with additional attributes" do
      calias = create(:alias, character: reply.character)
      reply.update!(character_alias: calias)

      get :show, params: { id: post.id }

      expect(response.status).to eq(200)
      expect(response.body).to include(post.subject)
      expect(response.body).to include('header-right')
    end

    it "renders HAML for logged in user" do
      character = create(:character)
      login_as(character.user)
      get :show, params: { id: post.id }
      expect(response.status).to eq(200)
      expect(response.body).to include('Join Thread')
    end

    it "flat view renders HAML properly" do
      get :show, params: { id: post.id, view: 'flat' }
      expect(response.status).to eq(200)
      expect(response.body).to include(post.subject)
      expect(response.body).not_to include('header-right')
    end

    it "displays quick switch properly" do
      login_as(reply.user)
      get :show, params: { id: post.id }
      expect(response.status).to eq(200)
    end
  end

  context "with at_id" do
    let(:post) { create(:post) }
    let(:second_last_reply) { post.replies.ordered.last(2).first }

    before(:each) do
      create_list(:reply, 5, post: post)
    end

    it "shows error if reply not found" do
      get :show, params: { id: post.id, at_id: -1 }
      expect(flash[:error]).to eq("Could not locate specified reply, defaulting to first page.")
      expect(assigns(:replies).count).to eq(5)
    end

    context "unread" do
      it "shows error if not logged in" do
        get :show, params: { id: post.id, at_id: 'unread' }
        expect(flash[:error]).to eq("Could not locate specified reply, defaulting to first page.")
        expect(assigns(:replies).count).to eq(5)
      end

      it "shows error if no unread" do
        post.mark_read(user)
        login_as(user)
        get :show, params: { id: post.id, at_id: 'unread' }
        expect(flash[:error]).to eq("Could not locate specified reply, defaulting to first page.")
        expect(assigns(:replies).count).to eq(5)
      end

      it "works" do
        post.mark_read(user, at_time: post.replies.ordered[2].created_at)
        expect(post.first_unread_for(user)).to eq(second_last_reply)
        login_as(user)
        get :show, params: { id: post.id, at_id: 'unread', per_page: 1 }
        expect(assigns(:replies)).to eq([second_last_reply])
        expect(assigns(:unread)).to eq(second_last_reply)
        expect(assigns(:paginate_params)['at_id']).to eq(second_last_reply.id)
      end
    end

    it "shows error when reply is wrong post" do
      get :show, params: { id: post.id, at_id: create(:reply).id }
      expect(flash[:error]).to eq("Could not locate specified reply, defaulting to first page.")
      expect(assigns(:replies).count).to eq(5)
    end

    context "with specified reply" do
      let(:last_reply) { post.replies.ordered.last }

      it "works" do
        get :show, params: { id: post.id, at_id: last_reply.id }
        expect(assigns(:replies)).to eq([last_reply])
        expect(assigns(:replies).current_page.to_i).to eq(1)
        expect(assigns(:replies).per_page).to eq(25)
      end

      it "works with page settings" do
        get :show, params: { id: post.id, at_id: second_last_reply.id, per_page: 1 }
        expect(assigns(:replies)).to eq([second_last_reply])
        expect(assigns(:replies).current_page.to_i).to eq(1)
        expect(assigns(:replies).per_page).to eq(1)
      end

      it "prioritizes incompatible page settings" do
        get :show, params: { id: post.id, at_id: second_last_reply.id, per_page: 1, page: 2 }
        expect(assigns(:replies)).to eq([last_reply])
        expect(assigns(:replies).current_page.to_i).to eq(2)
        expect(assigns(:replies).per_page).to eq(1)
      end
    end
  end

  context "page=unread" do
    let(:time) { 5.minutes.ago }
    let!(:reply) { Timecop.freeze(time) { create(:reply, post: post, user: post.user) } }

    before(:each) do
      login_as(user)
      Timecop.freeze(time + 1.second) { create(:reply, post: post, user: post.user) }
      Timecop.freeze(time + 2.seconds) { create(:reply, post: post, user: post.user) }
    end

    it "goes to the end if you're up to date" do
      post.mark_read(user)
      get :show, params: { id: post.id, page: 'unread', per_page: 1 }
      expect(assigns(:page)).to eq(3)
    end

    it "goes to beginning if you've never read it" do
      get :show, params: { id: post.id, page: 'unread' }
      expect(assigns(:page)).to eq(1)
    end

    it "goes to post page if you're behind" do
      post.mark_read(user, at_time: reply.created_at)
      get :show, params: { id: post.id, page: 'unread', per_page: 1 }
      expect(assigns(:page)).to eq(2)
    end
  end

  context "with author" do
    let(:post) { create(:post, user: user, authors_locked: true, with_icon: true, with_character: true) }

    before(:each) { login_as(user) }

    it "works" do
      get :show, params: { id: post.id }
      expect(response).to have_http_status(200)
    end

    it "sets reply variable using build_new_reply_for" do
      # mock the post lookup so we can mock post.build_new_reply_for
      relation = Post.with_display_attributes
      allow(Post).to receive(:with_display_attributes).and_return(relation)
      allow(relation).to receive(:find_by).with({ id: post.id.to_s }).and_return(post)

      allow(post).to receive(:build_new_reply_for).and_call_original
      expect(post).to receive(:build_new_reply_for).with(user, an_instance_of(ActionController::Parameters).and(be_empty))
      expect(controller).to receive(:setup_layout_gon).and_call_original

      get :show, params: { id: post.id }
      expect(response).to have_http_status(200)
      expect(assigns(:reply)).not_to be_nil
      expect(assigns(:javascripts)).to include('posts/show', 'posts/editor')
    end

    it "prefills the reply from a draft param" do
      get :show, params: { id: post.id, draft: { content: 'prefilled text' } }
      expect(response).to have_http_status(200)
      expect(assigns(:reply).content).to eq('prefilled text')
    end

    it "restores a reply attempted before logging in" do
      session[:attempted_reply] = { content: 'attempted text' }
      get :show, params: { id: post.id }
      expect(assigns(:reply).content).to eq('attempted text')
      expect(session[:attempted_reply]).to be_nil
    end

    it "ignores a draft param that isn't a hash" do
      get :show, params: { id: post.id, draft: 'abc' }
      expect(response).to have_http_status(200)
      expect(assigns(:reply).content).to be_blank
    end
  end

  context "with non-author who can write" do
    let(:post) { create(:post, authors_locked: false, with_icon: true, with_character: true) }

    before(:each) { login_as(user) }

    it "works" do
      get :show, params: { id: post.id }
      expect(response).to have_http_status(200)
    end

    it "sets reply variable using build_new_reply_for" do
      # mock the post lookup so we can mock post.build_new_reply_for
      relation = Post.with_display_attributes
      allow(Post).to receive(:with_display_attributes).and_return(relation)
      allow(relation).to receive(:find_by).with({ id: post.id.to_s }).and_return(post)

      allow(post).to receive(:build_new_reply_for).and_call_original
      expect(post).to receive(:build_new_reply_for).with(user, an_instance_of(ActionController::Parameters).and(be_empty)).and_call_original

      get :show, params: { id: post.id }
      expect(response).to have_http_status(200)
      expect(assigns(:reply)).not_to be_nil
    end
  end

  context "with user who cannot write" do
    it "works and does not call build_new_reply_for" do
      post = create(:post, authors_locked: true)

      # mock the post lookup so we can mock post.build_new_reply_for
      relation = Post.with_display_attributes
      allow(Post).to receive(:with_display_attributes).and_return(relation)
      allow(relation).to receive(:find_by).with({ id: post.id.to_s }).and_return(post)

      login_as(user)
      expect(post).not_to receive(:build_new_reply_for)

      get :show, params: { id: post.id }
      expect(response).to have_http_status(200)
      expect(assigns(:reply)).to be_nil
    end
  end
  # TODO WAY more tests

  describe "paging through replies" do
    let(:post) { create(:post, user: user) }
    let!(:replies) { Array.new(9) { create(:reply, post: post, user: user) } }

    # The same pages the old LIMIT/OFFSET query returned.
    def offset_page(scope, page, per)
      scope.ordered.offset((page - 1) * per).limit(per).pluck(:id)
    end

    before(:each) do
      replies[3].destroy!
      # Deleting renumbers later replies; a gap can still come from writes that skip callbacks.
      Reply.where(id: replies[8].id).update_all(reply_order: 50) # rubocop:disable Rails/SkipsModelValidations
    end

    it "returns the same replies as LIMIT/OFFSET on every page" do
      [1, 2, 4].each do |per|
        pages = (8.0 / per).ceil
        (1..pages).each do |page|
          get :show, params: { id: post.id, page: page, per_page: per }
          expect(assigns(:replies).map(&:id)).to eq(offset_page(post.replies, page, per)), "per_page #{per}, page #{page}"
          expect(assigns(:replies).total_pages).to eq(pages)
          expect(assigns(:replies).current_page).to eq(page)
        end
      end
    end

    it "pages from a linked reply" do
      at = replies[5].reload
      get :show, params: { id: post.id, at_id: at.id, per_page: 2, page: 2 }
      expected = offset_page(post.replies.where('reply_order >= ?', at.reply_order), 2, 2)
      expect(assigns(:replies).map(&:id)).to eq(expected)
    end

    it "keeps the joined columns" do
      get :show, params: { id: post.id, per_page: 2 }
      reply = assigns(:replies).first
      expect(reply.username).to eq(user.username)
      expect(reply).to respond_to(:user_deleted)
    end
  end
end
