RSpec.describe Api::V1::FavoritesController do
  describe "GET index" do
    it "requires login", :show_in_doc do
      get :index
      expect(response).to have_http_status(401)
      expect(response.parsed_body['errors'][0]['message']).to eq("You must be logged in to view that page.")
    end

    it "returns empty with no favorites" do
      api_login
      get :index
      expect(response).to have_http_status(200)
      expect(response.parsed_body['favorites']).to eq([])
    end

    it "returns the user's favorites of each type", :show_in_doc do
      user = api_login
      favorited_user = create(:user)
      board = create(:board)
      favorited_post = create(:post)
      user_fav = create(:favorite, user: user, favorite: favorited_user)
      board_fav = create(:favorite, user: user, favorite: board)
      post_fav = create(:favorite, user: user, favorite: favorited_post)
      create(:favorite, favorite: create(:post)) # another user's favorite

      get :index
      expect(response).to have_http_status(200)
      expect(response.parsed_body['favorites']).to eq([
        {
          'id'            => board_fav.id,
          'favorite_type' => 'Board',
          'favorite_id'   => board.id,
          'favorite'      => { 'id' => board.id, 'name' => board.name },
        },
        {
          'id'            => post_fav.id,
          'favorite_type' => 'Post',
          'favorite_id'   => favorited_post.id,
          'favorite'      => { 'id' => favorited_post.id, 'subject' => favorited_post.subject },
        },
        {
          'id'            => user_fav.id,
          'favorite_type' => 'User',
          'favorite_id'   => favorited_user.id,
          'favorite'      => { 'id' => favorited_user.id, 'username' => favorited_user.username },
        },
      ])
    end

    it "hides the names of deleted users" do
      user = api_login
      favorited_user = create(:user)
      create(:favorite, user: user, favorite: favorited_user)
      favorited_user.update!(deleted: true)

      get :index
      expect(response.parsed_body['favorites'][0]['favorite']).to eq({ 'id' => favorited_user.id, 'username' => '(deleted user)' })
    end

    it "leaves out favorited posts the user cannot view" do
      user = api_login
      visible = create(:post)
      hidden = create(:post)
      blocked = create(:post, authors_locked: true)
      create(:favorite, user: user, favorite: visible)
      create(:favorite, user: user, favorite: hidden)
      create(:favorite, user: user, favorite: blocked)
      hidden.update!(privacy: :private)
      create(:block, blocking_user: blocked.user, blocked_user: user, hide_me: :posts)

      get :index
      expect(response.parsed_body['favorites'].pluck('favorite_id')).to eq([visible.id])
      expect(response.headers['Total'].to_i).to eq(1)
    end

    it "shows favorited access-listed posts to viewers" do
      user = api_login
      access_post = create(:post, privacy: :access_list, viewers: [user])
      create(:favorite, user: user, favorite: access_post)

      get :index
      expect(response.parsed_body['favorites'].pluck('favorite_id')).to eq([access_post.id])
    end

    it "paginates" do
      user = api_login
      create_list(:post, 26).each { |favorited_post| create(:favorite, user: user, favorite: favorited_post) }

      get :index, params: { page: 2 }
      expect(response.parsed_body['favorites'].size).to eq(1)
      expect(response.headers['Total'].to_i).to eq(26)
    end
  end

  describe "POST create" do
    it "requires login", :show_in_doc do
      post :create, params: { post_id: create(:post).id }
      expect(response).to have_http_status(401)
      expect(response.parsed_body['errors'][0]['message']).to eq("You must be logged in to view that page.")
    end

    it "requires a favorite", :show_in_doc do
      api_login
      post :create
      expect(response).to have_http_status(422)
      expect(response.parsed_body['errors'][0]['message']).to eq("No favorite specified.")
    end

    it "requires only one favorite" do
      api_login
      expect { post :create, params: { post_id: create(:post).id, board_id: create(:board).id } }.not_to change { Favorite.count }
      expect(response).to have_http_status(422)
      expect(response.parsed_body['errors'][0]['message']).to eq("Only one of user_id, board_id and post_id can be given.")
    end

    it "requires valid post", :show_in_doc do
      api_login
      post :create, params: { post_id: 0 }
      expect(response).to have_http_status(404)
      expect(response.parsed_body['errors'][0]['message']).to eq("Post could not be found.")
    end

    it "requires visible post", :show_in_doc do
      api_login
      private_post = create(:post, privacy: :private)
      expect { post :create, params: { post_id: private_post.id } }.not_to change { Favorite.count }
      expect(response).to have_http_status(403)
      expect(response.parsed_body['errors'][0]['message']).to eq("You do not have permission to perform this action.")
    end

    it "requires valid continuity" do
      api_login
      post :create, params: { board_id: 0 }
      expect(response).to have_http_status(404)
      expect(response.parsed_body['errors'][0]['message']).to eq("Continuity could not be found.")
    end

    it "requires valid user" do
      api_login
      post :create, params: { user_id: 0 }
      expect(response).to have_http_status(404)
      expect(response.parsed_body['errors'][0]['message']).to eq("User could not be found.")
    end

    it "does not favorite a deleted user" do
      api_login
      deleted_user = create(:user)
      deleted_user.update!(deleted: true)
      post :create, params: { user_id: deleted_user.id }
      expect(response).to have_http_status(404)
      expect(response.parsed_body['errors'][0]['message']).to eq("User could not be found.")
    end

    it "does not let users favorite themselves", :show_in_doc do
      user = api_login
      expect { post :create, params: { user_id: user.id } }.not_to change { Favorite.count }
      expect(response).to have_http_status(422)
      expect(response.parsed_body['errors'][0]['message']).to eq("User cannot favorite themself")
    end

    it "favorites a post", :show_in_doc do
      user = api_login
      favorited_post = create(:post)

      post :create, params: { post_id: favorited_post.id }
      expect(response).to have_http_status(201)

      favorite = Favorite.between(user, favorited_post)
      expect(response.parsed_body).to eq({
        'id'            => favorite.id,
        'favorite_type' => 'Post',
        'favorite_id'   => favorited_post.id,
        'favorite'      => { 'id' => favorited_post.id, 'subject' => favorited_post.subject },
      })
    end

    it "favorites a continuity", :show_in_doc do
      user = api_login
      board = create(:board)

      post :create, params: { board_id: board.id }
      expect(response).to have_http_status(201)

      favorite = Favorite.between(user, board)
      expect(response.parsed_body).to eq({
        'id'            => favorite.id,
        'favorite_type' => 'Board',
        'favorite_id'   => board.id,
        'favorite'      => { 'id' => board.id, 'name' => board.name },
      })
    end

    it "favorites a user", :show_in_doc do
      user = api_login
      favorited_user = create(:user)

      post :create, params: { user_id: favorited_user.id }
      expect(response).to have_http_status(201)

      favorite = Favorite.between(user, favorited_user)
      expect(response.parsed_body).to eq({
        'id'            => favorite.id,
        'favorite_type' => 'User',
        'favorite_id'   => favorited_user.id,
        'favorite'      => { 'id' => favorited_user.id, 'username' => favorited_user.username },
      })
    end

    it "returns an existing favorite", :show_in_doc do
      user = api_login
      favorited_post = create(:post)
      favorite = create(:favorite, user: user, favorite: favorited_post)

      expect { post :create, params: { post_id: favorited_post.id } }.not_to change { Favorite.count }
      expect(response).to have_http_status(200)
      expect(response.parsed_body['id']).to eq(favorite.id)
      expect(response.parsed_body['favorite_id']).to eq(favorited_post.id)
    end
  end

  describe "DELETE destroy" do
    it "requires login", :show_in_doc do
      delete :destroy, params: { id: 0 }
      expect(response).to have_http_status(401)
      expect(response.parsed_body['errors'][0]['message']).to eq("You must be logged in to view that page.")
    end

    it "requires valid favorite", :show_in_doc do
      api_login
      delete :destroy, params: { id: 0 }
      expect(response).to have_http_status(404)
      expect(response.parsed_body['errors'][0]['message']).to eq("Favorite could not be found.")
    end

    it "requires ownership of favorite", :show_in_doc do
      api_login
      favorite = create(:favorite, favorite: create(:post))
      delete :destroy, params: { id: favorite.id }
      expect(response).to have_http_status(403)
      expect(response.parsed_body['errors'][0]['message']).to eq("You do not have permission to perform this action.")
      expect(Favorite.exists?(favorite.id)).to be(true)
    end

    it "handles failed destroys" do
      user = api_login
      favorite = create(:favorite, user: user, favorite: create(:post))

      allow(Favorite).to receive(:find_by).and_call_original
      allow(Favorite).to receive(:find_by).with({ id: favorite.id.to_s }).and_return(favorite)
      allow(favorite).to receive(:destroy).and_return(false)
      expect(favorite).to receive(:destroy)

      delete :destroy, params: { id: favorite.id }

      expect(response).to have_http_status(422)
      expect(response.parsed_body['errors'][0]['message']).to eq('Favorite could not be removed.')
      expect(Favorite.exists?(favorite.id)).to be(true)
    end

    it "removes the favorite", :show_in_doc do
      user = api_login
      favorite = create(:favorite, user: user, favorite: create(:post))

      delete :destroy, params: { id: favorite.id }

      expect(response).to have_http_status(204)
      expect(response.parsed_body).to eq("")
      expect(Favorite.exists?(favorite.id)).to be(false)
    end

    it "removes a favorite of a post the user can no longer see" do
      user = api_login
      favorited_post = create(:post)
      favorite = create(:favorite, user: user, favorite: favorited_post)
      favorited_post.update!(privacy: :private)

      delete :destroy, params: { id: favorite.id }

      expect(response).to have_http_status(204)
      expect(Favorite.exists?(favorite.id)).to be(false)
    end
  end
end
