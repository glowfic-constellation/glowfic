RSpec.describe BugsController do
  describe "POST create" do
    it "requires login" do
      post :create
      expect(response).to redirect_to(root_url)
      expect(flash[:error]).to eq("You must be logged in to view that page.")
    end

    it "succeeds when logged in" do
      data = {
        response_text: 'abc',
        file_type: 'png',
        file_name: 'testfile.png',
        response_status: '200',
        response_body: '{}',
      }
      user_id = login
      user = User.find(user_id)
      params = data.merge(user_id: user.id)
      expect(ExceptionNotifier).to receive(:notify_exception).with(an_instance_of(Icon::UploadError), data: params)
      post :create, params: data
      expect(response.status).to eq(200)
      expect(response.parsed_body).to eq({})
    end

    it "shortens long response fields" do
      login
      expect(ExceptionNotifier).to receive(:notify_exception) do |_, data:|
        expect(data[:response_body].length).to eq(BugsController::MAX_FIELD_LENGTH)
      end
      post :create, params: { response_body: 'x' * 50_000 }
    end

    it "stops mailing after a few reports an hour from one account" do
      login
      expect(ExceptionNotifier).to receive(:notify_exception).exactly(BugsController::MAX_REPORTS_PER_HOUR).times
      (BugsController::MAX_REPORTS_PER_HOUR + 1).times { post :create, params: { response_text: 'abc' } }
      expect(response).to have_http_status(429)
    end
  end
end
