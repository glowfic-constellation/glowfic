RSpec.describe "Log out everywhere else" do
  it "ends the other browser's login, remember me included, and keeps this one" do
    user = create(:user, password: known_test_password)
    other = open_session
    other.post login_path, params: { username: user.username, password: known_test_password, remember_me: '1' }
    other.get edit_user_path(user)
    expect(other.response).to have_http_status(200)

    login(user)
    delete logout_others_path
    expect(response).to redirect_to(edit_user_path(user))
    expect(flash[:success]).to eq("You have been logged out everywhere else.")
    get edit_user_path(user)
    expect(response).to have_http_status(200)

    # redirect_to checks the main session's response, so check the other session's own
    other.get edit_user_path(user)
    expect(other.response).to have_http_status(302)
    expect(other.response.location).to eq(root_url)
    other.get edit_user_path(user) # the remember-me cookie doesn't log it back in
    expect(other.response).to have_http_status(302)
    expect(other.response.location).to eq(root_url)
  end

  it "ends API tokens made before it" do
    user = create(:user)
    old_token = Authentication.generate_api_token(user)
    user.update!(session_version: 1)

    get '/api/v1/favorites', headers: { Authorization: "Bearer #{old_token}" }
    expect(response).to have_http_status(401)

    get '/api/v1/favorites', headers: { Authorization: "Bearer #{Authentication.generate_api_token(user)}" }
    expect(response).to have_http_status(200)
  end

  it "keeps logins and tokens from before it existed" do
    user = create(:user)
    token = JWT.encode({ user_id: user.id, exp: 1.day.from_now.to_i }, Authentication.secret_key_api)
    get '/api/v1/favorites', headers: { Authorization: "Bearer #{token}" }
    expect(response).to have_http_status(200)
  end

  it "requires login" do
    delete logout_others_path
    expect(response).to redirect_to(root_url)
  end
end
