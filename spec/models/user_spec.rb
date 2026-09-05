RSpec.describe User do
  include ActiveJob::TestHelper

  describe "languages" do
    it "accepts a known interface language" do
      expect(build(:user, locale: 'es')).to be_valid
    end

    it "rejects an unknown interface language" do
      user = build(:user, locale: 'klingon')
      expect(user).not_to be_valid
      expect(user.errors[:locale]).to be_present
    end

    it "rejects an unknown writing language" do
      expect(build(:user, content_language: 'klingon')).not_to be_valid
    end

    it "allows both to be unset" do
      expect(build(:user, locale: nil, content_language: nil)).to be_valid
    end

    describe "#ui_locale" do
      it "is the user's language when the interface speaks it" do
        expect(build(:user, locale: 'es').ui_locale).to eq('es')
      end

      it "is nil when unset" do
        expect(build(:user, locale: nil).ui_locale).to be_nil
      end

      it "is nil for a language the interface no longer speaks" do
        allow(Glowfic::Locales).to receive(:ui_codes).and_return(['en'])
        expect(build(:user, locale: 'es').ui_locale).to be_nil
      end
    end

    describe "#writing_language" do
      it "is the user's writing language when set" do
        expect(build(:user, content_language: 'ja').writing_language).to eq('ja')
      end

      it "falls back to the first preferred language" do
        expect(build(:user, content_language: nil, preferred_languages: ['pt', 'es']).writing_language).to eq('pt')
      end

      it "falls back to the site default when nothing is set" do
        expect(build(:user, content_language: nil).writing_language).to eq('en')
      end
    end

    describe "preferred languages" do
      it "drops blanks and duplicates on save" do
        user = create(:user, preferred_languages: ['', 'es', 'es', nil, 'pt'])
        expect(user.reload.preferred_languages).to eq(['es', 'pt'])
      end

      it "rejects a language the site doesn't know" do
        user = build(:user, preferred_languages: ['es', 'klingon'])
        expect(user).not_to be_valid
        expect(user.errors[:preferred_languages].first).to include('klingon')
      end

      it "is empty by default" do
        expect(create(:user).preferred_languages).to eq([])
      end

      describe "#ui_locale" do
        it "uses the first preferred language the interface is translated into" do
          allow(Glowfic::Locales).to receive(:ui_codes).and_return(['en', 'es'])
          expect(build(:user, locale: nil, preferred_languages: ['de', 'es', 'en']).ui_locale).to eq('es')
        end

        it "lets an explicit interface language win over the preferences" do
          expect(build(:user, locale: 'en', preferred_languages: ['es']).ui_locale).to eq('en')
        end

        it "is nil when no preference is translated" do
          allow(Glowfic::Locales).to receive(:ui_codes).and_return(['en'])
          expect(build(:user, locale: nil, preferred_languages: ['de', 'fr']).ui_locale).to be_nil
        end
      end

      describe "#reading_languages" do
        it "is the preferences followed by the page language" do
          user = build(:user, preferred_languages: ['pt', 'es'])
          expect(user.reading_languages(:en)).to eq(['pt', 'es', 'en'])
        end

        it "does not repeat the page language when it is already preferred" do
          user = build(:user, preferred_languages: ['es', 'en'])
          expect(user.reading_languages(:es)).to eq(['es', 'en'])
        end

        it "is just the page language for a user with no preferences" do
          expect(build(:user).reading_languages(:en)).to eq(['en'])
        end
      end
    end
  end

  describe "password encryption" do
    it "should support nil salt_uuid" do
      user = create(:user)
      user.update_columns(salt_uuid: nil, crypted: user.send(:legacy_username_salted_sha1, 'test')) # rubocop:disable Rails/SkipsModelValidations
      user.reload
      expect(user.authenticate('test')).to eq(true)
    end

    it "should set and support salt_uuid" do
      user = create(:user, password: 'testpass')
      expect(user.salt_uuid).not_to be_nil
      expect(user.authenticate('testpass')).to eq(true)
    end
  end

  describe "bcrypt hashing" do
    it "stores new passwords as bcrypt and rejects wrong ones" do
      user = create(:user, password: 'testpass')
      expect(user.crypted).to start_with('$2')
      expect(user.reload.authenticate('testpass')).to eq(true)
      expect(user.authenticate('wrong')).to eq(false)
    end

    it "still accepts a legacy salted-SHA1 hash" do
      user = create(:user, password: 'testpass')
      user.update_columns(crypted: user.send(:legacy_salted_sha1, 'testpass')) # rubocop:disable Rails/SkipsModelValidations
      expect(user.reload.bcrypt_hash?).to eq(false)
      expect(user.authenticate('testpass')).to eq(true)
      expect(user.authenticate('wrong')).to eq(false)
    end

    it "upgrades a legacy hash to bcrypt on login" do
      user = create(:user, password: 'testpass')
      user.update_columns(crypted: user.send(:legacy_salted_sha1, 'testpass')) # rubocop:disable Rails/SkipsModelValidations
      auth = Authentication.new
      expect(auth.authenticate(user.username, 'testpass')).to be_truthy
      user.reload
      expect(user.bcrypt_hash?).to eq(true)
      expect(user.authenticate('testpass')).to eq(true)
    end

    it "does not authenticate a malformed bcrypt hash" do
      user = create(:user, password: 'testpass')
      user.update_columns(crypted: '$2a$garbage') # rubocop:disable Rails/SkipsModelValidations
      expect(user.authenticate('testpass')).to eq(false)
    end
  end

  it "should be unique by username" do
    user = create(:user, username: 'testuser1')
    new_user = build(:user, username: user.username.upcase)
    expect(new_user).not_to be_valid
  end

  describe "reserved usernames" do
    it "should not allow users to use the site message placeholder" do
      user = build(:user, username: 'Glowfic Constellation')
      expect(user).not_to be_valid
    end

    it "should not allow users to use the deleted user placeholder" do
      user = build(:user, username: '(deleted user)')
      expect(user).not_to be_valid
    end
  end

  describe "emails" do
    def generate_emailless_user
      user = build(:user, email: nil)
      user.send(:hash_password)
      user.save!(validate: false)
      user
    end

    it "should be unique by email case-insensitively" do
      user = create(:user, email: 'testuser1@example.com')
      new_user = build(:user, email: user.email.upcase)
      expect(new_user).not_to be_valid
    end

    it "should require emails on new accounts" do
      user = build(:user, email: '')
      expect(user).not_to be_valid
      user.email = 'testuser@example.com'
      expect(user).to be_valid
    end

    it "should allow users with no email to be changed" do
      generate_emailless_user # to have duplicate without email
      user = generate_emailless_user
      user.layout = 'starrydark'
      expect(user).to be_valid
      expect {
        user.save!
      }.not_to raise_error
    end

    it "should allow users with no email to get an email" do
      generate_emailless_user # to have duplicate without email
      user = generate_emailless_user
      user.email = 'testuser@example.com'
      expect(user).to be_valid
      expect {
        user.save!
      }.not_to raise_error
    end
  end

  describe "moieties" do
    it "allows blank moieties" do
      user = build(:user, moiety: '')
      expect(user).to be_valid
    end

    it "rejects invalid sizes" do
      user1 = build(:user, moiety: '12')
      expect(user1).not_to be_valid

      user2 = build(:user, moiety: '1234')
      expect(user2).not_to be_valid

      user3 = build(:user, moiety: '1234567')
      expect(user3).not_to be_valid
    end

    it "rejects invalid characters" do
      user1 = build(:user, moiety: '12345Z')
      expect(user1).not_to be_valid

      user2 = build(:user, moiety: '123 456')
      expect(user2).not_to be_valid
    end

    it "allows short moieties" do
      user = build(:user, moiety: 'ABC')
      expect(user).to be_valid
    end

    it "allows long moieties" do
      user = build(:user, moiety: '123ABC')
      expect(user).to be_valid
    end

    it "allows lowercase" do
      user = build(:user, moiety: '123abc')
      expect(user).to be_valid
    end
  end

  it "orders galleryless icons" do
    user = create(:user)
    icon3 = create(:icon, user: user, keyword: "c")
    icon4 = create(:icon, user: user, keyword: "d")
    icon1 = create(:icon, user: user, keyword: "a")
    icon2 = create(:icon, user: user, keyword: "b")
    expect(user.galleryless_icons).to eq([icon1, icon2, icon3, icon4])
  end

  describe "default editor" do
    it "rejects an unknown editor mode" do
      user = create(:user)
      user.default_editor = 'txt'
      expect(user.valid?).to eq(false)
    end

    it "still saves other settings when the stored editor mode is invalid" do
      user = create(:user)
      user.update_columns(default_editor: 'txt') # rubocop:disable Rails/SkipsModelValidations
      user.reload
      expect(user.update(per_page: 50)).to eq(true)
    end
  end

  describe "blocking" do
    it "correctly catches blocked interaction users" do
      blocker = create(:user)
      unblocked = create(:user)
      only_posts = create(:user)
      create(:block, blocking_user: blocker, blocked_user: only_posts, hide_them: :posts, block_interactions: false)
      blockees = create_list(:user, 3)
      blockees.each { |b| create(:block, blocking_user: blocker, blocked_user: b, block_interactions: true) }
      expect(blocker.can_interact_with?(unblocked)).to be(true)
      expect(blocker.can_interact_with?(only_posts)).to be(true)
      expect(blocker.can_interact_with?(blockees.first)).to be(false)
      expect(blocker.user_ids_uninteractable).to match_array(blockees.map(&:id))
      expect(blocker).not_to have_interaction_blocked(only_posts)
      expect(blocker).to have_interaction_blocked(blockees.first)
    end

    describe "content" do
      let(:user) { create(:user) }
      let(:blocking_post_user) { create(:user) }
      let(:blocking_content_user) { create(:user) }
      let(:blocked_post_user) { create(:user) }
      let(:blocked_content_user) { create(:user) }
      let(:irrelevant_blocker1) { create(:user) }
      let(:irrelevant_blocker2) { create(:user) }

      before(:each) do
        create(:block, blocking_user: blocking_post_user, blocked_user: user, hide_me: :posts)
        create(:block, blocking_user: blocking_content_user, blocked_user: user, hide_me: :all)
        create(:block, blocking_user: user, blocked_user: blocked_post_user, hide_them: :posts)
        create(:block, blocking_user: user, blocked_user: blocked_content_user, hide_them: :all)
        create(:block, blocking_user: irrelevant_blocker1, blocked_user: user, block_interactions: true)
        create(:block, blocking_user: irrelevant_blocker2, blocked_user: user, hide_them: :posts)
      end

      it "correctly handles all hidden post users" do
        expect(user.hidden_post_users).to match_array([blocking_post_user, blocking_content_user, blocked_post_user, blocked_content_user].map(&:id))
      end

      it "correctly handles just blocking post users" do
        expect(user.blocking_post_users).to match_array([blocking_post_user, blocking_content_user].map(&:id))
      end
    end
  end

  describe "archive" do
    let(:user) { create(:user, username: 'test') }

    it "succeeds" do
      user.archive
      expect(user.deleted).to be(true)
    end

    it "turns off email notifications" do
      user.update!(email_notifications: true)
      user.archive
      expect(user.deleted).to be(true)
      expect(user.email_notifications).to be(false)
    end

    it "removes ownership of settings" do
      setting = create(:setting, user: user, owned: true)
      user.archive
      expect(user.deleted).to be(true)
      expect(setting.reload.owned).to be(false)
    end

    it "does not change username when persisted" do
      user.archive
      user.reload
      expect(user.send(:[], :username)).to eq('test')
    end

    it "removes related blocks" do
      create(:block, blocking_user: user)
      create(:block, blocked_user: user)
      expect(Block.count).to be(2)
      user.archive
      expect(user.deleted).to be(true)
      expect(Block.count).to be(0)
    end

    it "regenerates flatposts" do
      post1 = create(:post, user: user)
      post2 = create(:post)
      create(:reply, post: post2, user: user)
      user.archive
      expect(GenerateFlatPostJob).to have_been_enqueued.with(post1.id).on_queue('high')
      expect(GenerateFlatPostJob).to have_been_enqueued.with(post2.id).on_queue('high')
    end
  end

  describe "visiblity caching" do
    let (:user) { create(:user) }

    before(:each) do
      create(:post, privacy: :access_list)
      create(:post, privacy: :private)
      create(:post)
      create(:post, user: user, privacy: :access_list)
      create(:post, privacy: :access_list, viewer_ids: [create(:user).id])
      PostViewer.create!(post: create(:post), user: create(:user))
    end

    it "handles no visible access-listed posts" do
      expect(user.visible_posts).to be_empty
    end

    context "with a visible post" do
      let (:visible_post) { create(:post, privacy: :access_list, viewer_ids: [user.id, create(:user).id]) }

      before(:each) { visible_post }

      it "handles one visible access-listed post" do
        expect(user.visible_posts).to eq([visible_post.id])
      end

      it "records the correct visible posts" do
        second_visible = create(:post, privacy: :access_list, viewer_ids: [user.id] + create_list(:user, 3).map(&:id))
        third_visible = create(:post, privacy: :access_list, viewer_ids: [user.id])
        expect(user.visible_posts).to match_array([visible_post.id, second_visible.id, third_visible.id])
        expect(Rails.cache.exist?(PostViewer.cache_string_for(user.id))).to be(true)
      end

      it "handles being removed from access list" do
        expect(user.visible_posts).to eq([visible_post.id])
        ids = visible_post.viewer_ids - [user.id]
        visible_post.update!(viewer_ids: ids)
        expect(PostViewer.where(user: user).pluck(:post_id)).to be_empty
        expect(Rails.cache.exist?(PostViewer.cache_string_for(user.id))).to be(false)
        expect(user.visible_posts).to be_empty
        expect(Post.visible_to(user)).not_to include(visible_post)
      end

      it "handles being added to an access list" do
        expect(user.visible_posts).to eq([visible_post.id])
        second_visible = create(:post, privacy: :access_list, viewer_ids: create_list(:user, 3).map(&:id))
        ids = second_visible.viewer_ids + [user.id]
        second_visible.update!(viewer_ids: ids)
        expect(Rails.cache.exist?(PostViewer.cache_string_for(user.id))).to be(false)
        expect(user.visible_posts).to match_array([visible_post.id, second_visible.id])
      end

      it "handles a new access-listed post" do
        expect(user.visible_posts).to eq([visible_post.id])
        expect(Rails.cache.exist?(PostViewer.cache_string_for(user.id))).to be(true)
        second_visible = create(:post, privacy: :access_list, viewer_ids: [user.id] + create_list(:user, 3).map(&:id))
        expect(Rails.cache.exist?(PostViewer.cache_string_for(user.id))).to be(false)
        expect(user.visible_posts).to match_array([visible_post.id, second_visible.id])
      end

      it "handles a post becoming access-listed" do
        public_post = create(:post)
        public_post.update!(privacy: :access_list, viewer_ids: [user.id])
        expect(Post.visible_to(user)).to include(visible_post)
      end

      it "handles a post becoming access-listed with existing PostViewer" do
        public_post = create(:post)
        PostViewer.create!(post: public_post, user: user)
        expect(user.visible_posts).to match_array([visible_post.id, public_post.id])
        public_post.update!(privacy: :access_list)
        expect(Post.visible_to(user)).to include(visible_post)
      end

      it "handles an access listed post becoming public" do
        expect(user.visible_posts).to eq([visible_post.id])
        expect(Rails.cache.exist?(PostViewer.cache_string_for(user.id))).to be(true)
        visible_post.update!(privacy: :public)
        expect(Post.all.visible_to(user)).to include(visible_post)
      end

      it "handles an access listed post becoming private" do
        expect(user.visible_posts).to eq([visible_post.id])
        expect(Post.visible_to(user)).to include(visible_post)
        visible_post.update!(privacy: :private)
        expect(Post.visible_to(user)).not_to include(visible_post)
      end
    end
  end

  describe "#update_flat_posts" do
    let(:user) { create(:user) }
    let(:post1) { create(:post, user: user) }
    let(:post2) { create(:post) }

    before(:each) do
      perform_enqueued_jobs do
        post1
        create(:reply, post: post2, user: user)
      end
    end

    it 'regenerates post when username is changed' do
      user.update!(username: 'foobar')
      expect(GenerateFlatPostJob).to have_been_enqueued.with(post1.id).on_queue('high')
      expect(GenerateFlatPostJob).to have_been_enqueued.with(post2.id).on_queue('high')
    end

    it 'does not regenerate when moiety is changed' do
      user.update!(moiety: '000000')
      expect(GenerateFlatPostJob).not_to have_been_enqueued.with(post1.id)
      expect(GenerateFlatPostJob).not_to have_been_enqueued.with(post2.id)
    end
  end

  describe "#has_permission?" do
    it "lets admins, mods and power users create OAuth applications" do
      aggregate_failures do
        expect(build(:admin_user).has_permission?(:create_oauth_applications)).to be(true)
        expect(build(:mod_user).has_permission?(:create_oauth_applications)).to be(true)
        expect(build(:power_user).has_permission?(:create_oauth_applications)).to be(true)
        expect(build(:user).has_permission?(:create_oauth_applications)).to be(false)
        expect(build(:reader_user).has_permission?(:create_oauth_applications)).to be(false)
      end
    end

    it "lets power users import posts but not moderate" do
      user = build(:power_user)
      aggregate_failures do
        expect(user.has_permission?(:import_posts)).to be(true)
        expect(user.has_permission?(:edit_posts)).to be(false)
        expect(user.has_permission?(:create_news)).to be(false)
      end
    end
  end

  describe "#as_json" do
    it "handles deleted users" do
      user = create(:user, deleted: true)
      expect(user.as_json).to match_hash({ id: user.id, username: '(deleted user)' })
    end
  end
end
