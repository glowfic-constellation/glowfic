RSpec.describe IndexesController do
  describe "GET index" do
    it "works logged out" do
      get :index
      expect(response).to have_http_status(200)
    end

    it "works logged in" do
      login
      get :index
      expect(response).to have_http_status(200)
      expect(assigns(:page_title)).to eq("Indexes")
    end

    it "works for reader account" do
      login_as(create(:reader_user))
      get :index
      expect(response).to have_http_status(200)
    end

    context "with private indexes" do
      render_views

      let(:owner) { create(:user) }
      let!(:public_index) { create(:index, name: 'Public index') }
      let!(:private_index) { create(:index, user: owner, name: 'Hidden index', privacy: :private) }
      let!(:access_list_index) { create(:index, user: owner, name: 'Listed index', privacy: :access_list) }

      it "hides them when logged out" do
        get :index
        expect(assigns(:indexes)).to eq([public_index])
        expect(response.body).not_to include('Hidden index')
        expect(response.body).not_to include('Listed index')
      end

      it "hides them from other users" do
        login
        get :index
        expect(assigns(:indexes)).to eq([public_index])
      end

      it "shows them to their owner" do
        login_as(owner)
        get :index
        expect(assigns(:indexes)).to eq([public_index, private_index, access_list_index])
      end
    end

    context "with views" do
      render_views

      it "counts only visible posts" do
        index = create(:index)
        create(:index_post, index: index, post: create(:post, privacy: :private))
        create(:index_post, index: index, post: create(:post))
        get :index
        row = response.parsed_body.at_xpath("//a[@href='/indexes/#{index.id}']/ancestor::tr")
        expect(row.css('td')[1].text.strip).to eq('1')
      end
    end
  end

  describe "GET new" do
    it "requires login" do
      get :new
      expect(response).to redirect_to(root_url)
      expect(flash[:error]).to eq("You must be logged in to view that page.")
    end

    it "requires full account" do
      login_as(create(:reader_user))
      get :new
      expect(response).to redirect_to(continuities_path)
      expect(flash[:error]).to eq("You do not have permission to create indexes.")
    end

    it "works logged in" do
      login
      get :new
      expect(response).to have_http_status(200)
      expect(assigns(:page_title)).to eq("New Index")
    end
  end

  describe "POST create" do
    it "requires login" do
      post :create
      expect(response).to redirect_to(root_url)
      expect(flash[:error]).to eq("You must be logged in to view that page.")
    end

    it "requires full account" do
      login_as(create(:reader_user))
      post :create
      expect(response).to redirect_to(continuities_path)
      expect(flash[:error]).to eq("You do not have permission to create indexes.")
    end

    it "requires valid index" do
      login
      post :create, params: { index: {} }
      expect(response).to have_http_status(200)
      expect(response).to render_template(:new)
      expect(flash[:error][:message]).to eq("Index could not be created because of the following problems:")
    end

    it "succeeds" do
      login
      name = 'ValidSection'
      post :create, params: { index: { name: name } }
      expect(response).to redirect_to(index_url(assigns(:index)))
      expect(flash[:success]).to eq("Index created.")
      expect(assigns(:index).name).to eq(name)
    end
  end

  describe "GET show" do
    let(:index) { create(:index) }

    it "requires valid index" do
      get :show, params: { id: -1 }
      expect(response).to redirect_to(indexes_url)
      expect(flash[:error]).to eq('Index could not be found.')
    end

    it "requires visible index" do
      index = create(:index, privacy: :private)
      get :show, params: { id: index.id }
      expect(response).to redirect_to(indexes_url)
      expect(flash[:error]).to eq('You do not have permission to view this index.')
    end

    it "works logged out" do
      get :show, params: { id: index.id }
      expect(response).to have_http_status(200)
      expect(assigns(:page_title)).to eq(index.name)
    end

    it "works logged in" do
      index = create(:index, privacy: :private)
      login_as(index.user)
      get :show, params: { id: index.id }
      expect(response).to have_http_status(200)
    end

    it "works for reader account" do
      login_as(create(:reader_user))
      get :show, params: { id: index.id }
      expect(response).to have_http_status(200)
    end

    it "orders sectionless posts correctly" do
      index = create(:index)
      post1 = create(:index_post, index: index)
      post2 = create(:index_post, index: index)
      post3 = create(:index_post, index: index)
      post2.update!(section_order: 0)
      post3.update!(section_order: 1)
      post1.update!(section_order: 2)
      get :show, params: { id: index.id }
      expect(assigns(:sectionless)).to eq([post2.post, post3.post, post1.post])
    end
  end

  describe "GET edit" do
    it "requires login" do
      get :edit, params: { id: -1 }
      expect(response).to redirect_to(root_url)
      expect(flash[:error]).to eq("You must be logged in to view that page.")
    end

    it "requires full account" do
      index = create(:index)
      index.user.update!(role_id: Permissible::READONLY)
      login_as(index.user)
      get :edit, params: { id: index.id }
      expect(response).to redirect_to(index_url(index))
      expect(flash[:error]).to eq('You do not have permission to modify this index.')
    end

    it "requires valid index" do
      login
      get :edit, params: { id: -1 }
      expect(response).to redirect_to(indexes_url)
      expect(flash[:error]).to eq('Index could not be found.')
    end

    it "requires permission" do
      login
      index = create(:index)
      get :edit, params: { id: index.id }
      expect(response).to redirect_to(index_url(index))
      expect(flash[:error]).to eq('You do not have permission to modify this index.')
    end

    it "requires permission to view an open index" do
      login
      index = create(:index, authors_locked: false, privacy: :private)
      get :edit, params: { id: index.id }
      expect(response).to redirect_to(index_url(index))
      expect(flash[:error]).to eq('You do not have permission to modify this index.')
    end

    context "with a post the editor cannot see" do
      let(:index) { create(:index, authors_locked: false) }
      let!(:visible) { create(:index_post, index: index).post }
      let!(:hidden) { create(:index_post, index: index, post: create(:post, privacy: :private)).post }

      it "lists only posts other editors can see" do
        login
        get :edit, params: { id: index.id }
        expect(response).to have_http_status(200)
        expect(assigns(:unsectioned_posts)).to eq([visible])
      end

      it "lists all posts for the owner" do
        login_as(index.user)
        get :edit, params: { id: index.id }
        expect(assigns(:unsectioned_posts)).to match_array([visible, hidden])
      end

      it "lists all posts for admins" do
        login_as(create(:admin_user))
        get :edit, params: { id: index.id }
        expect(assigns(:unsectioned_posts)).to match_array([visible, hidden])
      end
    end

    it "works" do
      index = create(:index)
      login_as(index.user)
      get :edit, params: { id: index.id }
      expect(response).to have_http_status(200)
      expect(assigns(:page_title)).to eq("Edit Index: #{index.name}")
    end
  end

  describe "PUT update" do
    it "lets another editor of an open index change its name but not its privacy or editors" do
      index = create(:index, authors_locked: false, privacy: :public, name: 'old')
      login
      put :update, params: { id: index.id, index: { name: 'new', privacy: :private, authors_locked: true } }
      expect(flash[:success]).to eq("Index updated.")
      index.reload
      expect(index.name).to eq('new')
      expect(index.privacy).to eq('public')
      expect(index.authors_locked).to eq(false)
    end

    it "lets the owner change its privacy and editors" do
      index = create(:index, authors_locked: false, privacy: :public)
      login_as(index.user)
      put :update, params: { id: index.id, index: { privacy: :private, authors_locked: true } }
      index.reload
      expect(index.privacy).to eq('private')
      expect(index.authors_locked).to eq(true)
    end

    it "requires login" do
      put :update, params: { id: -1 }
      expect(response).to redirect_to(root_url)
      expect(flash[:error]).to eq("You must be logged in to view that page.")
    end

    it "requires full account" do
      index = create(:index)
      index.user.update!(role_id: Permissible::READONLY)
      login_as(index.user)
      put :update, params: { id: index.id, index: { name: 'Renamed' } }
      expect(response).to redirect_to(index_url(index))
      expect(flash[:error]).to eq('You do not have permission to modify this index.')
      expect(index.reload.name).not_to eq('Renamed')
    end

    it "requires valid index" do
      login
      put :update, params: { id: -1 }
      expect(response).to redirect_to(indexes_url)
      expect(flash[:error]).to eq('Index could not be found.')
    end

    it "requires permission" do
      login
      index = create(:index)
      put :update, params: { id: index.id }
      expect(response).to redirect_to(index_url(index))
      expect(flash[:error]).to eq('You do not have permission to modify this index.')
    end

    it "requires valid index params" do
      index = create(:index)
      login_as(index.user)
      put :update, params: { id: index.id, index: { name: '' } }
      expect(response).to have_http_status(200)
      expect(response).to render_template(:edit)
      expect(flash[:error][:message]).to eq("Index could not be updated because of the following problems:")
    end

    it "succeeds" do
      index = create(:index)
      login_as(index.user)
      name = 'ValidSection' + index.name
      put :update, params: { id: index.id, index: { name: name } }
      expect(response).to redirect_to(index_url(index))
      expect(flash[:success]).to eq("Index updated.")
      expect(index.reload.name).to eq(name)
    end
  end

  describe "DELETE destroy" do
    it "requires login" do
      delete :destroy, params: { id: -1 }
      expect(response).to redirect_to(root_url)
      expect(flash[:error]).to eq("You must be logged in to view that page.")
    end

    it "requires full account" do
      index = create(:index)
      index.user.update!(role_id: Permissible::READONLY)
      login_as(index.user)
      delete :destroy, params: { id: index.id }
      expect(response).to redirect_to(index_url(index))
      expect(flash[:error]).to eq('You do not have permission to modify this index.')
      expect(Index.find_by(id: index.id)).to be_present
    end

    it "requires valid index" do
      login
      delete :destroy, params: { id: -1 }
      expect(response).to redirect_to(indexes_url)
      expect(flash[:error]).to eq('Index could not be found.')
    end

    it "requires permission" do
      login
      index = create(:index)
      delete :destroy, params: { id: index.id }
      expect(response).to redirect_to(index_url(index))
      expect(flash[:error]).to eq('You do not have permission to modify this index.')
    end

    it "does not let another editor of an open index delete it" do
      index = create(:index, authors_locked: false)
      login
      delete :destroy, params: { id: index.id }
      expect(response).to redirect_to(index_url(index))
      expect(flash[:error]).to eq("Only the index's owner can delete it.")
      expect(Index.find_by(id: index.id)).to be_present
    end

    it "works" do
      index = create(:index)
      login_as(index.user)
      delete :destroy, params: { id: index.id }
      expect(response).to redirect_to(indexes_url)
      expect(flash[:success]).to eq("Index deleted.")
      expect(Index.find_by(id: index.id)).to be_nil
    end

    it "handles destroy failure" do
      index = create(:index)
      section = create(:index_section, index: index)
      login_as(index.user)

      allow(Index).to receive(:find_by).and_call_original
      allow(Index).to receive(:find_by).with({ id: index.id.to_s }).and_return(index)
      allow(index).to receive(:destroy!).and_raise(ActiveRecord::RecordNotDestroyed, 'fake error')
      expect(index).to receive(:destroy!)

      delete :destroy, params: { id: index.id }

      expect(response).to redirect_to(index_url(index))
      expect(flash[:error]).to eq("Index could not be deleted.")
      expect(section.reload.index).to eq(index)
    end
  end
end
