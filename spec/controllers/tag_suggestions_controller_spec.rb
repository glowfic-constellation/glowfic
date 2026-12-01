RSpec.describe TagSuggestionsController do
  render_views

  let(:author) { create(:user) }
  let(:reader) { create(:user) }
  let(:post_record) { create(:post, user: author) }
  let(:tag) { create(:label) }

  describe "GET new" do
    it "requires login" do
      get :new, params: { post_id: post_record.id }
      expect(response).to redirect_to(root_url)
    end

    it "refuses readonly users" do
      login_as(create(:reader_user))
      get :new, params: { post_id: post_record.id }
      expect(response).to redirect_to(continuities_path)
    end

    it "handles a missing post" do
      login_as(reader)
      get :new, params: { post_id: -1 }
      expect(flash[:error]).to eq("Post could not be found.")
    end

    it "succeeds" do
      login_as(reader)
      get :new, params: { post_id: post_record.id }
      expect(response).to have_http_status(200)
    end
  end

  describe "POST create" do
    it "creates a suggestion" do
      login_as(reader)
      expect {
        post :create, params: { post_id: post_record.id, tag_suggestion: { tag_id: tag.id } }
      }.to change { TagSuggestion.count }.by(1)
      expect(flash[:success]).to eq("Suggestion recorded. The post author will review it.")
    end

    it "reports a tag the suggester can already see" do
      PostTag.create!(post: post_record, tag: tag)
      login_as(reader)
      post :create, params: { post_id: post_record.id, tag_suggestion: { tag_id: tag.id } }
      expect(flash[:error]).to eq("Tag is already applied to this post.")
    end

    it "gives the same confirmation for a silently deduped suggestion" do
      TagSuggestion.create!(post: post_record, user: create(:user), tag: tag, status: :rejected)
      login_as(reader)

      expect {
        post :create, params: { post_id: post_record.id, tag_suggestion: { tag_id: tag.id } }
      }.not_to change { TagSuggestion.count }
      expect(flash[:success]).to eq("Suggestion recorded. The post author will review it.")
      expect(flash[:error]).to be_nil
    end

    it "gives the same confirmation when the author has blocked the suggester" do
      create(:block, blocking_user: author, blocked_user: reader, block_interactions: true)
      login_as(reader)

      expect {
        post :create, params: { post_id: post_record.id, tag_suggestion: { tag_id: tag.id } }
      }.not_to change { TagSuggestion.count }
      expect(flash[:success]).to eq("Suggestion recorded. The post author will review it.")
    end

    it "re-renders on invalid input" do
      login_as(reader)
      post :create, params: { post_id: post_record.id, tag_suggestion: { tag_name: '' } }
      expect(response).to render_template(:new)
    end

    it "redirects when the post does not accept suggestions" do
      post_record.update!(allow_tag_suggestions: false)
      login_as(reader)

      expect {
        post :create, params: { post_id: post_record.id, tag_suggestion: { tag_id: tag.id } }
      }.not_to change { TagSuggestion.count }
      expect(flash[:error]).to eq("This post does not accept tag suggestions.")
    end

    it "does not offer the form when the post does not accept suggestions" do
      post_record.update!(allow_tag_suggestions: false)
      login_as(reader)
      get :new, params: { post_id: post_record.id }
      expect(flash[:error]).to eq("This post does not accept tag suggestions.")
    end
  end

  describe "GET index" do
    it "shows only the current user's posts' suggestions" do
      mine = TagSuggestion.create!(post: post_record, user: reader, tag: tag)
      TagSuggestion.create!(post: create(:post), user: reader, tag: create(:label))
      login_as(author)

      get :index
      expect(assigns(:pending)).to eq([mine])
    end

    it "lists resolved suggestions with an allow-again action for rejections" do
      rejected = TagSuggestion.create!(post: post_record, user: reader, tag: tag)
      rejected.reject!(resolver: author)
      accepted = TagSuggestion.create!(post: post_record, user: reader, tag: create(:label))
      accepted.accept!(resolver: author)
      login_as(author)

      get :index

      expect(assigns(:resolved)).to match_array([rejected, accepted])
      expect(response.body).to include("Permit again")
    end

    it "shows a co-author the suggestions on an author-locked post only" do
      coauthor = create(:user)
      locked = create(:post, user: author, authors_locked: true, unjoined_authors: [coauthor])
      open_post = create(:post, user: author, unjoined_authors: [coauthor])
      on_locked = TagSuggestion.create!(post: locked, user: reader, tag: tag)
      TagSuggestion.create!(post: open_post, user: reader, tag: tag)
      login_as(coauthor)

      get :index
      expect(assigns(:pending)).to eq([on_locked])
    end
  end

  describe "resolution" do
    let!(:suggestion) { TagSuggestion.create!(post: post_record, user: reader, tag: tag) }

    it "lets a co-author of an author-locked post accept" do
      coauthor = create(:user)
      locked = create(:post, user: author, authors_locked: true, unjoined_authors: [coauthor])
      on_locked = TagSuggestion.create!(post: locked, user: reader, tag: tag)
      login_as(coauthor)

      post :accept, params: { id: on_locked.id }
      expect(on_locked.reload).to be_accepted
    end

    it "applies a proposed tag under the name the author gives" do
      proposed = TagSuggestion.create!(post: post_record, user: reader, tag_type: 'Label', tag_name: 'bar fight')
      login_as(author)

      post :accept, params: { id: proposed.id, tag_name: 'Bar Fight' }
      expect(post_record.reload.labels.map(&:name)).to eq(['Bar Fight'])
      expect(flash[:success]).to eq("Tag Bar Fight applied.")
    end

    it "refuses a user who is not the author" do
      login_as(reader)
      post :accept, params: { id: suggestion.id }
      expect(flash[:error]).to eq("You do not have permission to resolve this suggestion.")
      expect(suggestion.reload).to be_pending
    end

    it "accepts" do
      login_as(author)
      post :accept, params: { id: suggestion.id }
      expect(post_record.reload.labels).to eq([tag])
    end

    it "rejects" do
      login_as(author)
      post :reject, params: { id: suggestion.id }
      expect(suggestion.reload).to be_rejected
    end

    it "allows a rejected tag to be suggested again" do
      suggestion.reject!(resolver: author)
      login_as(author)
      delete :allow_again, params: { id: suggestion.id }
      expect(TagSuggestion.find_by(id: suggestion.id)).to be_nil
    end

    it "handles a missing suggestion" do
      login_as(author)
      post :accept, params: { id: -1 }
      expect(flash[:error]).to eq("Suggestion could not be found.")
    end
  end
end
