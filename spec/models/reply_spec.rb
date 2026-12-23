RSpec.describe Reply do
  include ActionMailer::TestHelper

  describe "#has_icons?" do
    let(:user) { create(:user) }

    context "without character" do
      let(:reply) { create(:reply, user: user) }

      it "is true with avatar" do
        icon = create(:icon, user: user)
        user.update!(avatar: icon)
        user.reload

        expect(reply.character).to be_nil
        expect(reply.has_icons?).to eq(true)
      end

      it "is false without avatar" do
        expect(reply.character).to be_nil
        expect(reply.has_icons?).not_to eq(true)
      end
    end

    context "with character" do
      let(:character) { create(:character, user: user) }
      let(:reply) { create(:reply, user: user, character: character) }

      it "is true with default icon" do
        icon = create(:icon, user: user)
        character.update!(default_icon: icon)
        expect(reply.has_icons?).to eq(true)
      end

      it "is false without galleries" do
        expect(reply.has_icons?).not_to eq(true)
      end

      it "is true with icons in galleries" do
        gallery = create(:gallery, user: user)
        gallery.icons << create(:icon, user: user)
        character.galleries << gallery
        expect(reply.has_icons?).to eq(true)
      end

      it "is false without icons in galleries" do
        character.galleries << create(:gallery, user: user)
        expect(reply.has_icons?).not_to eq(true)
      end
    end
  end

  describe "#notify_other_authors" do
    it "does nothing if skip_notify is set" do
      notified_user = create(:user, email_notifications: true)
      post = create(:post, user: notified_user)

      expect {
        create(:reply, post: post, skip_notify: true)
      }.not_to have_enqueued_email
    end

    it "does nothing if the previous reply was yours" do
      notified_user = create(:user, email_notifications: true)
      post = create(:post, user: notified_user)

      reply = create(:reply, post: post, skip_notify: true)

      expect {
        create(:reply, post: post, user: reply.user)
      }.not_to have_enqueued_email
    end

    it "does nothing if the post was yours on the first reply" do
      notified_user = create(:user, email_notifications: true)
      post = create(:post, user: notified_user)

      expect {
        create(:reply, post: post, user: notified_user)
      }.not_to have_enqueued_email
    end

    it "does not send to authors with notifications off" do
      post = create(:post)
      expect(post.user.email_notifications).not_to eq(true)
      expect {
        create(:reply, post: post)
      }.not_to have_enqueued_email
    end

    it "does not send to emailless users" do
      user = create(:user)
      user.update_columns(email: nil) # rubocop:disable Rails/SkipsModelValidations
      post = create(:post, user: user)
      expect {
        create(:reply, post: post)
      }.not_to have_enqueued_email
    end

    it "does not send to authors who can no longer see the post" do
      user = create(:user, email_notifications: true)
      post = create(:post, privacy: :access_list, unjoined_authors: [user])
      expect(post).not_to be_visible_to(user)
      expect {
        create(:reply, post: post, user: post.user)
        create(:reply, post: post)
      }.not_to have_enqueued_email
    end

    it "does not send to users who have opted out of owed" do
      user = create(:user, email_notifications: true)
      post = create(:post, user: user)
      post.opt_out_of_owed(user)
      expect {
        create(:reply, post: post)
      }.not_to have_enqueued_email
    end

    it "sends to all other active authors if previous reply wasn't yours" do
      notified_user = create(:user, email_notifications: true)
      post = create(:post, user: notified_user)

      another_notified_user = create(:user, email_notifications: true)
      create(:reply, user: another_notified_user, post: post, skip_notify: true)

      clear_enqueued_jobs
      reply = nil
      expect {
        reply = create(:reply, post: post)
      }.to have_enqueued_email(UserMailer, :post_has_new_reply).twice
      assert_enqueued_email_with(UserMailer, :post_has_new_reply, args: [notified_user.id, reply.id])
      assert_enqueued_email_with(UserMailer, :post_has_new_reply, args: [another_notified_user.id, reply.id])
    end

    it "sends if the post was yours but previous reply wasn't" do
      notified_user = create(:user, email_notifications: true)
      post = create(:post, user: notified_user)

      another_notified_user = create(:user, email_notifications: true)
      create(:reply, user: another_notified_user, post: post, skip_notify: true)

      clear_enqueued_jobs
      reply = nil
      expect {
        reply = create(:reply, post: post, user: notified_user)
      }.to have_enqueued_email(UserMailer, :post_has_new_reply)
      assert_enqueued_email_with(UserMailer, :post_has_new_reply, args: [another_notified_user.id, reply.id])
    end
  end

  describe "authors interactions" do
    it "does not update can_owe upon creating a reply" do
      post = create(:post)
      reply = create(:reply, post: post)

      expect(post.author_for(reply.user).can_owe).to be(true)
      create(:reply, user: reply.user, post: post)
      expect(post.author_for(reply.user).can_owe).to be(true)

      author = post.author_for(reply.user)
      author.can_owe = false
      author.save!

      expect(post.author_for(reply.user).can_owe).to be(false)
      create(:reply, user: reply.user, post: post)
      expect(post.author_for(reply.user).can_owe).to be(false)
    end
  end

  describe ".ordered" do
    let(:post) { create(:post) }

    it "orders replies" do
      first_reply = create(:reply, post: post)
      second_reply = create(:reply, post: post)
      third_reply = create(:reply, post: post)
      expect(post.replies.ordered).to eq([first_reply, second_reply, third_reply])
    end

    it "orders replies by reply_order, not created_at" do
      first_reply = Timecop.freeze(post.created_at + 1.second) { create(:reply, post: post) }
      second_reply = Timecop.freeze(first_reply.created_at - 5.seconds) { create(:reply, post: post) }
      third_reply = Timecop.freeze(first_reply.created_at - 3.seconds) { create(:reply, post: post) }
      expect(post.replies.ordered).not_to eq(post.replies.order(:created_at))
      expect(post.replies.order(:created_at)).to eq([second_reply, third_reply, first_reply])
      expect(post.replies.ordered).to eq([first_reply, second_reply, third_reply])
    end

    it "orders replies by reply order not ID" do
      first_reply = create(:reply, post: post)
      second_reply = create(:reply, post: post)
      third_reply = create(:reply, post: post)
      second_reply.update_columns(reply_order: 2) # rubocop:disable Rails/SkipsModelValidations
      third_reply.update_columns(reply_order: 1) # rubocop:disable Rails/SkipsModelValidations
      expect(post.replies.ordered).to eq([first_reply, third_reply, second_reply])
    end
  end

  describe "deleting a reply in the middle of a post" do
    let(:post) { Timecop.freeze(3.days.ago) { create(:post) } }
    let!(:replies) { Array.new(4) { |i| Timecop.freeze(2.days.ago + i.minutes) { create(:reply, post: post, user: post.user) } } }

    it "closes the gap in the order" do
      replies[1].destroy!
      expect(post.replies.ordered.pluck(:id, :reply_order)).to eq([[replies[0].id, 0], [replies[2].id, 1], [replies[3].id, 2]])
    end

    it "does not mark the later replies as updated" do
      expect { replies[1].destroy! }.not_to change { replies.last(2).map { |reply| reply.reload.updated_at } }
    end

    it "does not count as a new tag" do
      post.reload.update!(status: :hiatus)
      expect { Reply.find(replies[1].id).destroy! }.not_to change { post.reload.slice(:tagged_at, :status, :last_reply_id) }
    end

    it "leaves other posts alone" do
      other = create_list(:reply, 2, post: create(:post))
      expect { replies[0].destroy! }.not_to change { other.map { |reply| reply.reload.reply_order } }
    end

    it "does not run a query per later reply" do
      updates = 0
      counter = ->(*, payload) { updates += 1 if payload[:sql].start_with?('UPDATE "replies"') }
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { Reply.find(replies[0].id).destroy! }
      expect(updates).to eq(1)
    end
  end

  describe "#destroy_subsequent_replies" do
    it "works" do
      post = create(:post)
      replies = create_list(:reply, 2, post: post)
      reply = create(:reply, post: post)
      create_list(:reply, 2, post: post)
      expect { reply.send(:destroy_subsequent_replies) }.to change { Reply.count }.by(-3)
      expect(Reply.where(id: replies.map(&:id)).count).to eq(2)
      expect(Reply.find_by(id: reply.id)).not_to be_present
      expect(post.reload.last_reply_id).to eq(replies[1].id)
    end
  end

  describe "#update_flat_post" do
    include ActiveJob::TestHelper

    let(:user) { create(:user) }
    let(:reply) { create(:reply, user: user, icon: create(:icon, user: user), character: create(:character, user: user)) }

    before(:each) do
      perform_enqueued_jobs { reply }
    end

    it "queues on update" do
      reply.update!(content: 'new text')
      expect(GenerateFlatPostJob).to have_been_enqueued.with(reply.post_id).on_queue('high')
    end

    it "queues on deletion" do
      reply.destroy!
      expect(GenerateFlatPostJob).to have_been_enqueued.with(reply.post_id).on_queue('high')
    end

    it "does not queue on update if 'skip_regenerate' is set" do
      reply.skip_regenerate = true
      reply.update!(content: 'new text')
      expect(GenerateFlatPostJob).not_to have_been_enqueued.with(reply.post_id)
    end

    it "does not queue on destroy if 'skip_regenerate' is set" do
      reply.skip_regenerate = true
      reply.destroy!
      expect(GenerateFlatPostJob).not_to have_been_enqueued.with(reply.post_id)
    end
  end

  describe "Writable" do
    describe "#name" do
      let(:user) { create(:user) }
      let(:character) { create(:character, user: user) }
      let(:reply) { create(:reply, character: character, user: user) }

      it "works without alias" do
        expect(reply.name).to eq(character.name)
      end

      it "works with alias" do
        calias = create(:alias, character: character)
        reply.update!(character_alias: calias)
        expect(reply.name).to eq(calias.name)
      end
    end

    describe "#word_count" do
      it "caches the word count on save" do
        reply = create(:reply, content: 'one two three four five')
        expect(reply.read_attribute(:word_count)).to eq(5)
        expect(reply.word_count).to eq(5)
      end

      it "strips HTML before counting" do
        reply = create(:reply, content: '<strong>one</strong> two three')
        expect(reply.read_attribute(:word_count)).to eq(3)
      end

      it "recomputes when content changes" do
        reply = create(:reply, content: 'one two')
        reply.update!(content: 'one two three four')
        expect(reply.read_attribute(:word_count)).to eq(4)
      end

      it "returns the cached value rather than recomputing" do
        reply = create(:reply, content: 'one two three')
        reply.update_columns(word_count: 999) # rubocop:disable Rails/SkipsModelValidations
        expect(reply.word_count).to eq(999)
      end
    end

    describe "#editor_mode" do
      it "treats a blank editor mode as unset" do
        reply = create(:reply, editor_mode: nil)
        reply.update!(editor_mode: '', content: 'edited')
        expect(reply.reload.editor_mode).to be_nil
      end
    end
  end

  describe "rendered content" do
    it "stores sanitized HTML when created" do
      reply = create(:reply, content: "<p>hi</p><script>bad()</script>")
      expect(reply.rendered_content).to eq(Reply.render_content(reply.content, reply.editor_mode))
      expect(reply.rendered_content).not_to include('script')
      expect(reply.rendered_content_version).to eq(Reply::RENDER_VERSION)
    end

    it "re-renders when the content or editor mode changes" do
      reply = create(:reply, content: "*one*", editor_mode: 'md')
      reply.update!(content: "*two*")
      expect(reply.rendered_content).to include('two')
      reply.update!(editor_mode: 'html')
      expect(reply.rendered_content).to eq(Reply.render_content("*two*", 'html'))
    end

    it "does not offer stored HTML for unsaved edits" do
      reply = create(:reply, content: "old")
      reply.content = "new"
      expect(reply.current_rendered_content).to be_nil
    end

    it "does not offer stored HTML from an older render version" do
      reply = create(:reply)
      reply.update_columns(rendered_content_version: Reply::RENDER_VERSION - 1) # rubocop:disable Rails/SkipsModelValidations
      expect(reply.reload.current_rendered_content).to be_nil
    end

    it "is not audited" do
      expect(Reply.non_audited_columns).to include('rendered_content', 'rendered_content_version')
    end
  end
end
