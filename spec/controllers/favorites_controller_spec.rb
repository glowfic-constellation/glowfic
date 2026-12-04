RSpec.describe FavoritesController do
  describe "GET index" do
    it "succeeds when logged out" do
      get :index
      expect(response).to redirect_to(root_url)
      expect(flash[:error]).to eq("You must be logged in to view that page.")
    end

    it "succeeds when logged in" do
      login
      get :index
      expect(response.status).to eq(200)
    end

    it "has no posts when no favorites" do
      login
      get :index
      expect(assigns(:posts)).to be_empty
    end

    context "it only shows favorites" do
      let_it_be(:user) { create(:user) }
      let_it_be(:user_post) { create(:post, user: user) }
      let_it_be(:post) { create(:post) }
      let_it_be(:board) { create(:board, creator: user) }
      let_it_be(:board_post) { create(:post, board: board) }
      let_it_be(:board_user_post) { create(:post, board: board, user: user) }

      it "shows user's post when user is favorited" do
        favorite = create(:favorite, favorite: user)
        login_as(favorite.user)
        get :index
        expect(assigns(:posts)).to match_array([user_post, board_user_post])
      end

      it "shows post when post is favorited" do
        favorite = create(:favorite, favorite: post)
        login_as(favorite.user)
        get :index
        expect(assigns(:posts)).to match_array([post])
      end

      it "shows board posts when board is favorited" do
        favorite = create(:favorite, favorite: board)
        login_as(favorite.user)
        get :index
        expect(assigns(:posts)).to match_array([board_post, board_user_post])
      end

      it "shows both post and user post when post and user are favorited" do
        favorite = create(:favorite, favorite: post)
        favorite = create(:favorite, user: favorite.user, favorite: user)
        login_as(favorite.user)
        get :index
        expect(assigns(:posts)).to match_array([post, user_post, board_user_post])
      end

      it "shows both post and board post when post and board are favorited" do
        favorite = create(:favorite, favorite: post)
        favorite = create(:favorite, user: favorite.user, favorite: board)
        login_as(favorite.user)
        get :index
        expect(assigns(:posts)).to match_array([post, board_post, board_user_post])
      end

      it "shows user and board posts when board and user are favorited" do
        favorite = create(:favorite, favorite: user)
        favorite = create(:favorite, user: favorite.user, favorite: board)
        login_as(favorite.user)
        get :index
        expect(assigns(:posts)).to match_array([user_post, board_post, board_user_post])
      end

      it "does not duplicate posts if both a user post and user are favorited" do
        favorite = create(:favorite, favorite: user_post)
        favorite = create(:favorite, user: favorite.user, favorite: user)
        login_as(favorite.user)
        get :index
        expect(assigns(:posts)).to match_array([user_post, board_user_post])
      end

      it "does not duplicate posts if both a board post and board are favorited" do
        favorite = create(:favorite, favorite: board_post)
        favorite = create(:favorite, user: favorite.user, favorite: board)
        login_as(favorite.user)
        get :index
        expect(assigns(:posts)).to match_array([board_post, board_user_post])
      end

      it "handles all three types simultaneously" do
        favorite = create(:favorite, favorite: post)
        favorite = create(:favorite, user: favorite.user, favorite: board)
        favorite = create(:favorite, user: favorite.user, favorite: user)
        login_as(favorite.user)
        get :index
        expect(assigns(:posts)).to match_array([board_post, board_user_post, user_post, post])
      end

      it "orders favorited posts correctly" do
        user_post.update!(tagged_at: 2.minutes.ago)
        board_post.update!(tagged_at: 5.minutes.ago)
        board_user_post.update!(tagged_at: Time.zone.now)
        favorite = create(:favorite, favorite: board)
        create(:favorite, user: favorite.user, favorite: user)
        login_as(favorite.user)
        get :index
        expect(assigns(:posts)).to eq([board_user_post, user_post, board_post])
      end
    end

    context "with the grouped view" do
      render_views

      let(:user) { create(:user) }
      let(:private_post) { create(:post, privacy: :private, subject: 'Secret subject') }

      before(:each) { login_as(user) }

      it "leaves out a favorited post the user can't see" do
        create(:favorite, user: user, favorite: private_post)
        get :index, params: { view: 'bucket' }
        expect(response).to have_http_status(200)
        expect(response.body).not_to include('Secret subject')
      end

      it "shows favorites the user can see" do
        create(:favorite, user: user, favorite: create(:post, subject: 'Public subject'))
        create(:favorite, user: user, favorite: create(:board, name: 'Favorite board'))
        create(:favorite, user: user, favorite: create(:user, username: 'Favoriteuser'))
        get :index, params: { view: 'bucket' }
        expect(response.body).to include('Public subject', 'Favorite board', 'Favoriteuser')
      end
    end

    it "hides ignored posts with that option" do
      user = create(:user, hide_from_all: true)
      favorited = create(:user)
      create(:favorite, user: user, favorite: favorited)
      coauthor = create(:user)
      board = create(:board, authors: [favorited, coauthor])
      board.ignore(user)
      create(:post, board: board, user: coauthor)

      post = create(:post, user: favorited)
      post.ignore(user)

      visible_post = create(:post, user: favorited)
      login_as(user)
      get :index
      expect(assigns(:posts)).to eq([visible_post])
    end
  end

  describe "POST create" do
    it "requires login" do
      post :create
      expect(response).to redirect_to(root_url)
      expect(flash[:error]).to eq("You must be logged in to view that page.")
    end

    it "requires a valid param" do
      login
      post :create
      expect(response).to redirect_to(continuities_path)
      expect(flash[:error]).to eq('No favorite specified.')
    end

    it "requires valid user if given" do
      login
      post :create, params: { user_id: -1 }
      expect(response).to redirect_to(users_path)
      expect(flash[:error]).to eq('User could not be found.')
    end

    it "requires valid post if given" do
      login
      post :create, params: { post_id: -1 }
      expect(response).to redirect_to(posts_path)
      expect(flash[:error]).to eq('Post could not be found.')
    end

    it "does not favorite a post the user can't see" do
      private_post = create(:post, privacy: :private)
      login
      expect { post :create, params: { post_id: private_post.id } }.not_to change { Favorite.count }
      expect(response).to redirect_to(posts_url)
      expect(flash[:error]).to eq('Post could not be found.')
    end

    it "requires valid board if given" do
      login
      post :create, params: { board_id: -1 }
      expect(response).to redirect_to(continuities_path)
      expect(flash[:error]).to eq('Continuity could not be found.')
    end

    it "handles invalid favorite" do
      user = create(:user)
      login_as(user)
      post :create, params: { user_id: user.id }
      expect(response).to redirect_to(user_path(user))
      expect(flash[:error][:message]).to eq('Favorite could not be saved because of the following problems:')
    end

    it "favorites a user" do
      user = create(:user)
      fav = create(:user)
      login_as(user)
      post :create, params: { user_id: fav.id }
      expect(Favorite.between(user, fav)).not_to be_nil
      expect(response).to redirect_to(user_url(fav))
      expect(flash[:success]).to eq("Your favorite has been saved.")
    end

    it "favorites a post" do
      user = create(:user)
      fav = create(:post)
      login_as(user)
      post :create, params: { post_id: fav.id }
      expect(Favorite.between(user, fav)).not_to be_nil
      expect(response).to redirect_to(post_url(fav))
      expect(flash[:success]).to eq("Your favorite has been saved.")
    end

    it "favorites a post with a page/per redirect" do
      user = create(:user)
      fav = create(:post)
      login_as(user)
      post :create, params: { post_id: fav.id, page: 3, per_page: 10 }
      expect(Favorite.between(user, fav)).not_to be_nil
      expect(response).to redirect_to(post_url(fav, page: 3, per_page: 10))
      expect(flash[:success]).to eq("Your favorite has been saved.")
    end

    it "favorites a post without a page redirect for first page" do
      user = create(:user)
      fav = create(:post)
      login_as(user)
      post :create, params: { post_id: fav.id, page: 1, per_page: 25 }
      expect(Favorite.between(user, fav)).not_to be_nil
      expect(response).to redirect_to(post_url(fav))
      expect(flash[:success]).to eq("Your favorite has been saved.")
    end

    it "favorites a board" do
      user = create(:user)
      board = create(:board)
      login_as(user)
      post :create, params: { board_id: board.id }
      expect(Favorite.between(user, board)).not_to be_nil
      expect(response).to redirect_to(continuity_url(board))
      expect(flash[:success]).to eq("Your favorite has been saved.")
    end
  end

  describe "DELETE destroy" do
    it "requires login" do
      delete :destroy, params: { id: -1 }
      expect(response).to redirect_to(root_url)
      expect(flash[:error]).to eq("You must be logged in to view that page.")
    end

    it "requires valid favorite" do
      login
      delete :destroy, params: { id: -1 }
      expect(response).to redirect_to(favorites_url)
      expect(flash[:error]).to eq("Favorite could not be found.")
    end

    it "requires your favorite" do
      login
      delete :destroy, params: { id: create(:favorite, favorite: create(:user)).id }
      expect(response).to redirect_to(favorites_url)
      expect(flash[:error]).to eq("You do not have permission to modify this favorite.")
    end

    it "destroys board favorite" do
      favorite = create(:favorite, favorite: create(:board))
      login_as(favorite.user)
      delete :destroy, params: { id: favorite.id }
      expect(response).to redirect_to(continuity_url(favorite.favorite))
      expect(flash[:success]).to eq("Favorite removed.")
    end

    it "destroys post favorite" do
      favorite = create(:favorite, favorite: create(:post))
      login_as(favorite.user)
      delete :destroy, params: { id: favorite.id }
      expect(response).to redirect_to(post_url(favorite.favorite))
      expect(flash[:success]).to eq("Favorite removed.")
    end

    it "destroys user favorite" do
      favorite = create(:favorite, favorite: create(:user))
      login_as(favorite.user)
      delete :destroy, params: { id: favorite.id }
      expect(response).to redirect_to(user_url(favorite.favorite))
      expect(flash[:success]).to eq("Favorite removed.")
    end

    it "handles destroy failure" do
      favorite = create(:favorite, favorite: create(:post))
      login_as(favorite.user)

      allow(Favorite).to receive(:find_by).and_call_original
      allow(Favorite).to receive(:find_by).with({ id: favorite.id.to_s }).and_return(favorite)
      allow(favorite).to receive(:destroy!).and_raise(ActiveRecord::RecordNotDestroyed, 'fake error')
      expect(favorite).to receive(:destroy!)

      delete :destroy, params: { id: favorite.id }

      expect(response).to redirect_to(favorites_path)
      expect(flash[:error]).to eq("Favorite could not be deleted.")
      expect(Favorite.find_by(id: favorite.id)).not_to be_nil
    end
  end
end
