# frozen_string_literal: true
RSpec.describe CharacterAlias do
  describe "#update_flat_posts" do
    let(:calias) { create(:alias) }
    let(:user) { calias.character.user }
    let(:thread) { create(:post, user: user, character: calias.character, character_alias: calias) }
    let(:reply) { create(:reply, user: user, character: calias.character, character_alias: calias) }

    before(:each) do
      create(:reply, user: user, character: calias.character) # doesn't use the alias
      thread
      reply
    end

    it "regenerates threads that use the alias when it is renamed" do
      expect(GenerateFlatPostJob).to receive(:enqueue_bulk).with(thread.id)
      expect(GenerateFlatPostJob).to receive(:enqueue_bulk).with(reply.post_id)
      calias.update!(name: "New name")
    end

    it "regenerates threads that use the alias when it is deleted" do
      expect(GenerateFlatPostJob).to receive(:enqueue_bulk).with(thread.id)
      expect(GenerateFlatPostJob).to receive(:enqueue_bulk).with(reply.post_id)
      Audited.audit_class.as_user(user) { calias.destroy! }
    end
  end
end
