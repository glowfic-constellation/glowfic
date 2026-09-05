RSpec.describe ApplicationController do
  controller do
    def index
      render json: { zone: Time.zone.name, locale: I18n.locale }
    end

    def create
      render json: {}
    end

    def show
      render template: 'sessions/index' # used by check_tos for a GET with a layout
    end

    def destroy
      obj = User.find_by(id: params[:id])
      begin
        obj.destroy!
      rescue ActiveRecord::RecordNotDestroyed => e
        render_errors(obj, action: 'deleted', class_name: 'Object', err: e)
      else
        flash[:success] = "Object removed."
      end
    end
  end

  describe "#set_locale" do
    def locale_for(headers: {}, params: {})
      request.headers.merge!(headers)
      get :index, params: params
      response.parsed_body['locale']
    end

    it "defaults to English when nothing asks for anything else" do
      expect(locale_for).to eq('en')
    end

    it "uses the language the browser asks for" do
      expect(locale_for(headers: { 'HTTP_ACCEPT_LANGUAGE' => 'es' })).to eq('es')
    end

    it "ignores the region the browser asks for" do
      expect(locale_for(headers: { 'HTTP_ACCEPT_LANGUAGE' => 'es-MX' })).to eq('es')
    end

    it "respects the browser's quality values" do
      expect(locale_for(headers: { 'HTTP_ACCEPT_LANGUAGE' => 'de;q=0.8,es;q=0.9' })).to eq('es')
    end

    it "prefers a language with no quality value over an explicitly lower one" do
      expect(locale_for(headers: { 'HTTP_ACCEPT_LANGUAGE' => 'de;q=0.8,es' })).to eq('es')
    end

    it "skips languages the interface hasn't been translated into" do
      expect(locale_for(headers: { 'HTTP_ACCEPT_LANGUAGE' => 'de,es' })).to eq('es')
    end

    it "falls back to English when the browser asks for nothing available" do
      expect(locale_for(headers: { 'HTTP_ACCEPT_LANGUAGE' => 'de,fr' })).to eq('en')
    end

    it "uses the logged-in user's setting" do
      login_as(create(:user, locale: 'es'))
      expect(locale_for).to eq('es')
    end

    it "uses the first of the user's preferred languages that is translated" do
      login_as(create(:user, locale: nil, preferred_languages: ['de', 'es']))
      expect(locale_for).to eq('es')
    end

    it "prefers the user's explicit interface language over their preferences" do
      login_as(create(:user, locale: 'en', preferred_languages: ['es']))
      expect(locale_for).to eq('en')
    end

    it "prefers the user's setting over the browser's" do
      login_as(create(:user, locale: 'es'))
      expect(locale_for(headers: { 'HTTP_ACCEPT_LANGUAGE' => 'de' })).to eq('es')
    end

    it "falls back for a user whose language is no longer translated" do
      login_as(create(:user, locale: 'es'))
      allow(Glowfic::Locales).to receive(:ui_codes).and_return(['en'])
      expect(locale_for).to eq('en')
    end

    it "lets an explicit locale param win, so a link can be shared in one language" do
      login_as(create(:user, locale: 'en'))
      expect(locale_for(params: { locale: 'es' })).to eq('es')
    end

    it "ignores an unusable locale param" do
      expect(locale_for(params: { locale: 'nonsense' })).to eq('en')
    end

    it "puts the locale back after the request" do
      before = I18n.locale
      locale_for(headers: { 'HTTP_ACCEPT_LANGUAGE' => 'es' })
      expect(I18n.locale).to eq(before)
    end
  end

  describe "#set_timezone" do
    it "uses the user's time zone within the block" do
      current_zone = Time.zone.name
      different_zone = ActiveSupport::TimeZone.all.detect { |z| z.name != current_zone }.name
      login_as(create(:user, timezone: different_zone))

      get :index
      expect(response.parsed_body['zone']).to eq(different_zone)
    end

    it "succeeds when logged out" do
      current_zone = Time.zone.name
      get :index
      expect(response.parsed_body['zone']).to eq(current_zone)
    end

    it "succeeds when logged in user has no zone set" do
      current_zone = Time.zone.name
      login_as(create(:user, timezone: nil))
      get :index
      expect(response.parsed_body['zone']).to eq(current_zone)
    end
  end

  describe "#show_password_warning" do
    let(:warning) { "Because Marri accidentally made passwords a bit too secure, you must log back in to continue using the site." }

    it "shows no warning if logged out" do
      get :index
      expect(flash.now[:error]).not_to eq(warning)
    end

    it "shows no warning for users with salt_uuid" do
      user = create(:user)
      login_as(user)
      expect(user.salt_uuid).not_to be_nil
      get :index
      expect(flash.now[:error]).not_to eq(warning)
    end

    it "shows warning if salt_uuid not set" do
      user = create(:user)
      login_as(user)
      user.update_columns(salt_uuid: nil) # rubocop:disable Rails/SkipsModelValidations
      get :index
      expect(flash.now[:error]).to eq(warning)
    end
  end

  describe "#posts_from_relation" do
    let(:site_testing) { create(:board, id: Board::ID_SITETESTING) }
    let(:default_post_ids) { Array.new(26) { create(:post).id } }

    it "gets posts" do
      post = create(:post)
      relation = Post.where.not(id: nil)
      expect(controller.send(:posts_from_relation, relation)).to match_array([post])
    end

    it "will return a blank array if applicable" do
      create(:post)
      relation = Post.where(id: nil)
      expect(controller.send(:posts_from_relation, relation)).to be_blank
    end

    it "skips posts in site testing" do
      post = create(:post, board: site_testing)
      expect(Post.where(id: post.id).no_tests).to be_blank
      relation = Post.where(id: post.id)
      expect(controller.send(:posts_from_relation, relation, no_tests: true)).to be_blank
    end

    it "can be made to show site testing posts" do
      post = create(:post, board: site_testing)
      relation = Post.where(id: post.id)
      expect(controller.send(:posts_from_relation, relation, no_tests: false)).not_to be_blank
    end

    it "paginates by default" do
      relation = Post.where(id: default_post_ids)
      fetched_posts = controller.send(:posts_from_relation, relation)
      expect(fetched_posts.total_pages).to eq(2)
    end

    it "loads reply counts for the page after the page query, not in it" do
      post = create(:post)
      create_list(:reply, 2, post: post)
      relation = Post.where(id: post.id)

      paginated = controller.send(:posts_from_relation, relation)
      expect(paginated.to_sql).not_to include('reply_count')
      expect(paginated.first.reply_count).to eq(2)

      unpaginated = controller.send(:posts_from_relation, relation, with_pagination: false)
      expect(unpaginated.to_sql).to include('reply_count')
      expect(unpaginated.first.reply_count).to eq(2)
    end

    it "allows pagination to be disabled" do
      relation = Post.where(id: default_post_ids)
      fetched_posts = controller.send(:posts_from_relation, relation, with_pagination: false)
      expect(fetched_posts).not_to respond_to(:total_pages)
    end

    it "fetches correct authors, reply counts and content warnings" do
      post1 = create(:post)
      warning1 = create(:content_warning)
      post2 = create(:post, content_warnings: [warning1])
      post2_reply = create(:reply, post: post2)
      warning2 = create(:content_warning)
      post3 = create(:post, content_warnings: [warning1, warning2])
      post3_user2 = create(:user)
      post3_user3 = create(:user)
      create_list(:reply, 25, post: post3, user: post3_user2)
      create_list(:reply, 10, post: post3, user: post3_user3)
      post3.post_authors.find_by(user_id: post3_user3.id).update!(can_owe: false)

      id_list = [post1.id, post2.id, post3.id]
      relation = Post.where(id: id_list).ordered_by_id
      fetched_posts = controller.send(:posts_from_relation, relation)
      expect(fetched_posts.count).to eq(3)
      expect(fetched_posts.map(&:id)).to match_array(id_list)

      fetched1 = fetched_posts[0]
      fetched2 = fetched_posts[1]
      fetched3 = fetched_posts[2]

      expect(fetched1.has_content_warnings?).not_to eq(true)
      expect(fetched2.has_content_warnings?).to eq(true)
      expect(fetched3.has_content_warnings?).to eq(true)
      expect(fetched2.content_warnings).to match_array([warning1])
      expect(fetched3.content_warnings).to match_array([warning1, warning2])

      expect(fetched1.reply_count).to eq(0)
      expect(fetched2.reply_count).to eq(1)
      expect(fetched3.reply_count).to eq(35)

      expect(fetched1.joined_authors).to match_array([post1.user])
      expect(fetched2.joined_authors).to match_array([post2.user, post2_reply.user])
      expect(fetched3.joined_authors).to match_array([post3.user, post3_user2, post3_user3])
      expect(fetched1.joined_author_ids).to match_array([post1.user_id])
      expect(fetched2.joined_author_ids).to match_array([post2.user_id, post2_reply.user_id])
      expect(fetched3.joined_author_ids).to match_array([post3.user_id, post3_user2.id, post3_user3.id])
    end

    context "locked to full users" do
      before(:each) do
        stub_env('POSTS_LOCKED_FULL', 'yep')
      end

      it "hides all posts from logged out users" do
        ids = [
          create(:post, privacy: :private).id,
          create(:post, privacy: :public).id,
          create(:post, privacy: :registered).id,
          create(:post, privacy: :full_accounts).id,
        ]

        relation = Post.where(id: ids)
        fetched_posts = controller.send(:posts_from_relation, relation)
        expect(fetched_posts).to be_empty
      end

      it "hides all posts from logged in reader users" do
        ids = [
          create(:post, privacy: :private).id,
          create(:post, privacy: :public).id,
          create(:post, privacy: :registered).id,
          create(:post, privacy: :full_accounts).id,
        ]

        user = create(:reader_user)
        login_as(user)

        relation = Post.where(id: ids)
        fetched_posts = controller.send(:posts_from_relation, relation)
        expect(fetched_posts).to be_empty
      end

      it "works normally for full users" do
        ids = [
          create(:post, privacy: :private).id,
          create(:post, privacy: :public).id,
          create(:post, privacy: :registered).id,
          create(:post, privacy: :full_accounts).id,
        ]

        user = create(:user)
        login_as(user)

        relation = Post.where(id: ids)
        fetched_posts = controller.send(:posts_from_relation, relation)
        expect(fetched_posts.count).to eq(3)
      end
    end

    context "when logged in" do
      let(:user) { create(:user) }

      before(:each) { login_as(user) }

      it "returns empty array if no visible posts" do
        hidden_post = create(:post, privacy: :private)
        expect(hidden_post).not_to be_visible_to(user)

        relation = Post.where(id: hidden_post.id)
        fetched_posts = controller.send(:posts_from_relation, relation)
        expect(fetched_posts).to be_empty
      end

      it "filters array if mixed visible and not visible posts" do
        hidden_post = create(:post, privacy: :private)
        public_post = create(:post, privacy: :public)
        own_post = create(:post, user: user, privacy: :public)

        relation = Post.where(id: [hidden_post.id, public_post.id, own_post.id])
        fetched_posts = controller.send(:posts_from_relation, relation)
        expect(fetched_posts).to match_array([public_post, own_post])
      end

      it "sets opened_ids and unread_ids properly" do
        other_user = create(:user)
        time = 5.minutes.ago
        unopened2, partread, read1, read2, hidden_unread, hidden_partread = posts = Timecop.freeze(time) do
          create(:post) # post; unopened1
          unopened2 = create(:post) # post, reply
          partread = create(:post) # post, reply
          read1 = create(:post) # post
          read2 = create(:post) # post, reply
          hidden_unread = create(:post) # post
          hidden_partread = create(:post) # post, reply

          partread.mark_read(user)
          read1.mark_read(user)
          hidden_partread.mark_read(user)

          [unopened2, partread, read1, read2, hidden_unread, hidden_partread]
        end

        Timecop.freeze(time + 1.minute) do
          create(:reply, post: unopened2) # unopened2_reply
          create(:reply, post: partread) # partread_reply
          create(:reply, post: read2) # read2_reply
          create(:reply, post: hidden_partread) # hidden_partread_reply

          read2.mark_read(user)
          partread.reload
          partread.mark_read(other_user)
        end

        hidden_unread.ignore(user)
        hidden_partread.ignore(user)

        relation = Post.where(id: posts.map(&:id))
        fetched_posts = controller.send(:posts_from_relation, relation)
        expect(fetched_posts).to match_array(posts)
        expect(assigns(:opened_ids)).to match_array([partread, read1, read2, hidden_partread].map(&:id))
        expect(assigns(:unread_ids)).to match_array([partread, hidden_partread].map(&:id))
      end

      it "only looks up the opened posts on the page" do
        elsewhere = create(:post)
        elsewhere.mark_read(user)
        on_page = create(:post)

        controller.send(:posts_from_relation, Post.where(id: on_page.id))
        expect(assigns(:opened_ids)).to be_empty
      end

      it "can calculate unread count" do
        other_user = create(:user)

        unread_post = create(:post, num_replies: 3)
        read_post = create(:post, num_replies: 2)
        one_unread = create(:post)
        two_unread = create(:post, num_replies: 1)

        read_post.mark_read(user)
        one_unread.mark_read(user)
        one_unread.reload
        one_unread.mark_read(other_user)
        two_unread.mark_read(user)

        create(:reply, post: one_unread)
        create_list(:reply, 2, post: two_unread)

        two_unread.reload
        two_unread.mark_read(other_user)

        posts = [unread_post, read_post, one_unread, two_unread]
        relation = Post.where(id: posts.map(&:id))

        fetched_posts = controller.send(:posts_from_relation, relation, with_unread: true)
        expect(fetched_posts).to match_array(posts)
        expect(assigns(:opened_ids)).to match_array([read_post.id, one_unread.id, two_unread.id])
        expect(assigns(:unread_ids)).to match_array([one_unread.id, two_unread.id])
        expect(assigns(:unread_counts)).to eq({
          one_unread.id => 1,
          two_unread.id => 2,
        })
      end

      it "uses an accurate post_count with blocked posts" do
        create(:post, privacy: :private)
        replyless = create(:post)
        replyful = create(:post)
        create_list(:reply, 2, post: replyful)
        blocked_user = create(:user)
        create(:block, blocking_user: user, blocked_user: blocked_user, hide_them: :posts)
        blocked = create(:post, user: blocked_user, authors_locked: true)

        relation = Post.where(id: [replyless, replyful, blocked].map(&:id))
        result = controller.send(:posts_from_relation, relation)
        expect(result.to_a).to match_array([replyless, replyful])
        expect(result.total_entries).to eq(2)
      end
    end

    context "when logged out" do
      it "returns empty array if no visible posts" do
        hidden_post = create(:post, privacy: :private)

        relation = Post.where(id: hidden_post.id)
        fetched_posts = controller.send(:posts_from_relation, relation)
        expect(fetched_posts).to be_empty
      end

      it "filters array if mixed visible and not visible posts" do
        hidden_post = create(:post, privacy: :private)
        public_post = create(:post, privacy: :public)
        conste_post = create(:post, privacy: :registered)
        full_post = create(:post, privacy: :full_accounts)

        relation = Post.where(id: [hidden_post, public_post, conste_post, full_post].map(&:id))
        fetched_posts = controller.send(:posts_from_relation, relation)
        expect(fetched_posts).to match_array([public_post])
      end
    end

    it 'preserves post order' do
      post1 = create(:post)
      post2 = create(:post)
      post3 = create(:post)
      post4 = create(:post)

      expect(controller.send(:posts_from_relation, Post.order(tagged_at: :asc))).to eq([post1, post2, post3, post4])
      expect(controller.send(:posts_from_relation, Post.all.ordered)).to eq([post4, post3, post2, post1])
    end

    it 'preserves post order with pagination' do
      relation = Post.where(id: default_post_ids)
      expect(controller.send(:posts_from_relation, relation.order(:tagged_at, :id)).map(&:id)).to eq(default_post_ids[0..24])
      expect(controller.send(:posts_from_relation, relation.ordered).map(&:id)).to eq(default_post_ids.reverse[0..24])
    end

    it 'preserves post order with pagination disabled' do
      relation = Post.where(id: default_post_ids)
      expect(controller.send(:posts_from_relation, relation.order(:tagged_at, :id), with_pagination: false).ids).to eq(default_post_ids)
      expect(controller.send(:posts_from_relation, relation.order(tagged_at: :desc, id: :desc),
        with_pagination: false,).ids).to eq(default_post_ids.reverse)
    end

    it "uses an accurate custom post_count with joins and groups" do
      create(:post, privacy: :private) # hidden
      replyless = create(:post)
      replyful = create(:post)
      create_list(:reply, 2, post: replyful)

      login
      relation = Post.select("posts.*").left_joins(:replies).group("posts.id")
      result = controller.send(:posts_from_relation, relation, max: true)
      expect(result.to_a).to match_array([replyless, replyful])
      expect(result.total_entries).to eq(2)
    end

    it "uses an accurate post_count with site testing posts" do
      create(:post, privacy: :private)
      replyless = create(:post)
      replyful = create(:post)
      create_list(:reply, 2, post: replyful)
      testing = create(:post, board: site_testing)

      relation = Post.where(id: [replyless, replyful, testing].map(&:id))
      result = controller.send(:posts_from_relation, relation)
      expect(result.to_a).to match_array([replyless, replyful])
      expect(result.total_entries).to eq(2)
    end

    it "has more tests" do
      skip
    end
  end

  describe "#require_glowfic_domain" do
    it "redirects on valid requests" do
      ENV['DOMAIN_NAME'] ||= 'domaintest.host'
      get :index, params: { force_domain: true }
      expect(response).to have_http_status(301)
      expect(response).to redirect_to('https://domaintest.host/anonymous?force_domain=true')
    end

    it "does not redirect on post requests" do
      post :create, params: { force_domain: true }
      expect(response).to have_http_status(200)
    end

    it "does not redirect unless forced" do
      get :index
      expect(response).to have_http_status(200)
    end

    it "does not redirect API requests" do
      get :index, params: { force_domain: true }, xhr: true
      expect(response).to have_http_status(200)
    end

    it "does not redirect glowfic.com requests" do
      request.host = 'glowfic.com'
      get :index, params: { force_domain: true }
      expect(response).to have_http_status(200)
    end

    it "does not redirect staging requests" do
      request.host = 'glowfic-staging.herokuapp.com'
      get :index, params: { force_domain: true }
      expect(response).to have_http_status(200)
    end
  end

  describe "#page_view" do
    context "when logged out" do
      it "works by default" do
        expect(controller.send(:page_view)).to eq('icon')
      end

      it "can be overridden with a parameter" do
        controller.params[:view] = 'list'
        expect(session[:view]).to be_nil
        expect(controller.send(:page_view)).to eq('list')
        expect(session[:view]).to eq('list')
      end

      it "uses session variable if it exists" do
        session[:view] = 'list'
        expect(controller.send(:page_view)).to eq('list')
      end
    end

    context "when logged in" do
      it "works by default" do
        login
        expect(controller.send(:page_view)).to eq('icon')
      end

      it "uses account default if different" do
        user = create(:user, default_view: 'list')
        login_as(user)
        expect(controller.send(:page_view)).to eq('list')
      end

      it "is not overridden by session" do
        # also does not modify user default
        user = create(:user, default_view: 'list')
        login_as(user)
        session[:view] = 'icon'
        expect(controller.send(:page_view)).to eq('list')
        expect(user.reload.default_view).to eq('list')
      end

      it "can be overridden by params" do
        # also does not modify user default
        user = create(:user, default_view: 'list')
        login_as(user)
        controller.params[:view] = 'icon'
        expect(controller.send(:page_view)).to eq('icon')
        expect(user.reload.default_view).to eq('list')
      end
    end
  end

  describe "#check_tos" do
    render_views

    it "shows TOS prompt to logged in users" do
      user = create(:user, tos_version: nil)
      login_as(user)
      get :show, params: { force_tos: true, id: 1 }
      expect(response).to render_template('about/accept_tos')
    end

    it "shows TOS prompt to logged out users" do
      get :show, params: { force_tos: true, id: 1 }
      expect(response).to render_template(partial: 'about/_accept_tos')
    end
  end

  describe "#check_forced_logout" do
    controller do
      def index
        render json: { logged_in: current_user.present? }
      end
    end

    it "does not log out unsuspended undeleted" do
      user = create(:user)
      login_as(user)
      get :index
      expect(response.parsed_body['logged_in']).to be(true)
    end

    it "logs out suspended" do
      user = create(:user)
      login_as(user)
      user.role_id = Permissible::SUSPENDED
      user.save!
      get :index
      expect(response.parsed_body['logged_in']).to eq(false)
    end

    it "logs out deleted" do
      user = create(:user)
      login_as(user)
      user.deleted = true
      user.save!
      get :index
      expect(response.parsed_body['logged_in']).to eq(false)
    end
  end

  describe "#check_permanent_user" do
    it "sets the user from cookie" do
      current_zone = Time.zone.name
      different_zone = ActiveSupport::TimeZone.all.detect { |z| z.name != current_zone }.name
      user = create(:user, timezone: different_zone)
      cookies.signed[:user_id] = user.id

      get :index
      expect(response.parsed_body['zone']).to eq(different_zone)
    end
  end

  describe "#handle_invalid_token" do
    controller do
      def index
        raise ActionController::InvalidAuthenticityToken
      end

      def create
        raise ActionController::InvalidAuthenticityToken
      end
    end

    it "displays error" do
      get :index
      expect(response).to redirect_to(Rails.application.routes.url_helpers.root_path)
      expect(flash[:error]).to include("Oops, looks like your session expired!")
    end

    it "saves reply if present" do
      reply_param = build(:reply).attributes
      reply_param.each { |k, v| reply_param[k] = "" if v.nil? }
      post :create, params: { reply: reply_param }
      expect(flash[:error]).to include("Oops, looks like your session expired!")
      session_save = session[:attempted_reply].permit!
      expect(session_save.to_h).to eq(reply_param)
    end
  end

  describe "exception flow" do
    let!(:klass) { User }
    let!(:obj) { create(:user) }

    it "succeeds" do
      expect(obj).to receive(:destroy).and_call_original

      allow(klass).to receive(:find_by).with({ id: obj.id.to_s }).and_return(obj)
      expect(klass).to receive(:find_by)

      delete :destroy, params: { id: obj.id }
      aggregate_failures do
        expect(flash[:success]).to eq("Object removed.")
        expect(flash[:error]).to be_nil
      end
    end

    it "handles destroy failure with model errors" do
      expect(obj).to receive(:destroy) do
        obj.errors.add(:base, "fake error")
        false
      end

      allow(klass).to receive(:find_by).with({ id: obj.id.to_s }).and_return(obj)
      expect(klass).to receive(:find_by)

      delete :destroy, params: { id: obj.id }
      aggregate_failures do
        expect(flash[:success]).to be_nil
        expect(flash[:error]).to eq({
          message: "Object could not be deleted because of the following problems:",
          array: ["fake error"],
        })
      end
    end

    it "handles destroy failure with unknown errors" do
      allow(obj).to receive(:destroy).and_return(false)
      expect(obj).to receive(:destroy)

      allow(klass).to receive(:find_by).with({ id: obj.id.to_s }).and_return(obj)
      expect(klass).to receive(:find_by)

      expect(controller).to receive(:log_error)

      delete :destroy, params: { id: obj.id }
      aggregate_failures do
        expect(flash[:success]).to be_nil
        expect(flash[:error]).to eq("Object could not be deleted.")
      end
    end
  end
end
