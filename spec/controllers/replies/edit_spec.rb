RSpec.describe RepliesController, 'GET edit' do
  it "requires login" do
    get :edit, params: { id: -1 }
    expect(response).to redirect_to(root_url)
    expect(flash[:error]).to eq("You must be logged in to view that page.")
  end

  it "requires full account" do
    reply = create(:reply)
    user = reply.user
    user.update!(role_id: Permissible::READONLY)
    login_as(user)
    get :edit, params: { id: reply.id }
    expect(response).to redirect_to(post_path(reply.post))
    expect(flash[:error]).to eq("You do not have permission to modify this reply.")
  end

  it "requires valid reply" do
    login
    get :edit, params: { id: -1 }
    expect(response).to redirect_to(continuities_url)
    expect(flash[:error]).to eq("Post could not be found.")
  end

  it "requires post access" do
    reply = create(:reply)
    expect(reply.user_id).not_to eq(reply.post.user_id)
    expect(reply.post.visible_to?(reply.user)).to eq(true)

    reply.post.update!(privacy: :access_list) # a writer can read a private post, but not an access list without them
    reply.reload
    expect(reply.post.visible_to?(reply.user)).to eq(false)

    login_as(reply.user)
    get :edit, params: { id: reply.id }
    expect(response).to redirect_to(continuities_url)
    expect(flash[:error]).to eq("You do not have permission to view this post.")
  end

  it "requires reply access" do
    reply = create(:reply)
    login
    get :edit, params: { id: reply.id }
    expect(response).to redirect_to(post_url(reply.post))
    expect(flash[:error]).to eq("You do not have permission to modify this reply.")
  end

  it "works" do
    user = create(:user)
    reply = create(:reply, user: user)
    login_as(user)
    char1 = create(:character, user: user)
    char2 = create(:template_character, user: user)
    expect(controller).to receive(:build_template_groups).and_call_original
    expect(controller).to receive(:setup_layout_gon).and_call_original

    get :edit, params: { id: reply.id }
    expect(response).to render_template(:edit)
    expect(assigns(:page_title)).to eq(reply.post.subject)
    expect(assigns(:reply)).to eq(reply)
    expect(assigns(:post)).to eq(reply.post)

    # build_template_groups:
    expect(controller.gon.editor_user[:username]).to eq(user.username)
    # templates
    templates = assigns(:templates)
    expect(templates.length).to eq(2)
    template_chars = templates.first
    expect(template_chars).to eq(char2.template)
    templateless = templates.last
    expect(templateless.name).to eq('Templateless')
    expect(templateless.plucked_characters).to eq([[char1.id, char1.name]])
  end
end
