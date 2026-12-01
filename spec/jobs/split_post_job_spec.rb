RSpec.describe SplitPostJob do
  include ActiveJob::TestHelper

  before(:each) { clear_enqueued_jobs }

  let(:title) { 'test subject' }

  describe "validations" do
    let!(:reply) { create(:reply) }

    it "requires valid subject" do
      expect {
        SplitPostJob.perform_now(reply.id, '')
      }.to raise_error(RuntimeError, 'Invalid subject')
    end

    it "requires valid reply id" do
      expect {
        SplitPostJob.perform_now(-1, title)
      }.to raise_error(RuntimeError, "Couldn't find reply")
    end

    it "requires existing reply" do
      reply.destroy!
      expect {
        SplitPostJob.perform_now(reply.id, title)
      }.to raise_error(RuntimeError, "Couldn't find reply")
    end

    it "works" do
      expect {
        SplitPostJob.perform_now(reply.id, title)
      }.to change { Post.count }.by(1)

      post = Post.last
      expect(post.subject).to eq(title)
      expect(post.replies.count).to eq(0)
      expect(post.content).to eq(reply.content)
      expect(post.editor_mode).to eq(reply.editor_mode)
      expect(Reply.find_by(id: reply.id)).not_to be_present
    end
  end

  it "works with many replies" do
    user = create(:user)
    coauthor = create(:user)
    cameo = create(:user)
    new_user = create(:user)

    post = create(:post, user: user, unjoined_authors: [coauthor])
    create(:reply, post: post, user: cameo)
    100.times { |i| create(:reply, post: post, user: i.even? ? user : coauthor) }
    create(:reply, post: post, user: new_user)

    previous = post.replies.find_by(reply_order: 49)
    reply = post.replies.find_by(reply_order: 50)
    next_reply = post.replies.find_by(reply_order: 51)
    last = post.replies.last

    expect {
      SplitPostJob.perform_now(reply.id, title)
    }.to change { Post.count }.by(1).and change { Reply.count }.by(-1)

    post.reload
    expect(post.replies.count).to eq(50)
    expect(post.replies.ordered.last).to eq(previous)
    expect(post.last_reply_id).to eq(previous.id)
    expect(post.last_user_id).to eq(previous.user_id)
    expect(post.tagged_at).to eq(previous.created_at)
    expect(post.authors).to match_array([user, coauthor, cameo])

    new_post = Post.last
    expect(new_post.subject).to eq(title)
    expect(new_post.replies.count).to eq(51)
    expect(new_post.content).to eq(reply.content)
    expect(new_post.user_id).to eq(reply.user.id)
    expect(new_post.authors).to match_array([user, coauthor, new_user])
    expect(new_post.last_reply_id).to eq(last.id)
    expect(new_post.last_user_id).to eq(last.user_id)
    expect(new_post.tagged_at).to eq(last.created_at)
    expect(new_post.replies.ordered.first).to eq(next_reply)
    expect(Reply.find_by(id: reply.id)).not_to be_present
  end

  it "copies original post's properties" do
    user = create(:user)
    board = create(:board)
    section = create(:board_section, board: board)
    setting = create(:setting, name: 'setting')
    warning = create(:content_warning, name: 'warning')
    label = create(:label, name: 'label')
    post = create(:post, user: user, board: board, section: section, setting_ids: [setting.id], content_warning_ids: [warning.id],
      label_ids: [label.id],)
    reply = create(:reply, post: post, user: user)

    expect {
      SplitPostJob.perform_now(reply.id, title)
    }.to change { Post.count }.by(1).and change { Reply.count }.by(-1)

    new_post = Post.last
    expect(new_post.board).to eq(board)
    expect(new_post.section).to eq(section)
    expect(new_post.setting_ids).to match_array([setting.id])
    expect(new_post.content_warning_ids).to match_array([warning.id])
    expect(new_post.label_ids).to match_array([label.id])
  end

  it "keeps the original post's spoiler tags as spoilers" do
    user = create(:user)
    setting = create(:setting)
    label = create(:label)
    post = create(:post, user: user, spoiler_setting_ids: [setting.id], spoiler_label_ids: [label.id], allow_tag_suggestions: false)
    reply = create(:reply, post: post, user: user)

    SplitPostJob.perform_now(reply.id, title)

    new_post = Post.last
    expect(new_post.spoiler_setting_ids).to eq([setting.id])
    expect(new_post.spoiler_label_ids).to eq([label.id])
    expect(new_post.setting_ids).to be_empty
    expect(new_post.label_ids).to be_empty
    expect(new_post.allow_tag_suggestions).to be(false)
  end

  it "keeps the authors' settings" do
    user = create(:user)
    coauthor = create(:user)
    post = create(:post, user: user, unjoined_authors: [coauthor])
    create(:reply, post: post, user: coauthor)
    reply = create(:reply, post: post, user: user)
    create(:reply, post: post, user: coauthor)
    post.author_for(coauthor).update!(can_owe: false)

    SplitPostJob.perform_now(reply.id, title)

    author = Post.last.author_for(coauthor)
    expect(author.joined).to be(true)
    expect(author.can_owe).to be(false)
    expect(author.can_reply).to be(true)
  end

  it "keeps the access list of an access-listed post" do
    user = create(:user)
    viewer = create(:user)
    post = create(:post, user: user, privacy: :access_list, viewers: [viewer])
    reply = create(:reply, post: post, user: user)

    SplitPostJob.perform_now(reply.id, title)

    new_post = Post.last
    expect(new_post).to be_privacy_access_list
    expect(new_post.viewers).to eq([viewer])
    expect(new_post.visible_to?(viewer)).to be(true)
  end

  it "does not affect other posts" do
    user = create(:user)
    coauthor = create(:user)

    post = create(:post, user: user, unjoined_authors: [coauthor])
    10.times { |i| create(:reply, post: post, user: i.even? ? user : coauthor) }

    other_post = create(:post, num_replies: 10)

    expect {
      SplitPostJob.perform_now(post.replies.find_by(reply_order: 5).id, title)
    }.to change { Post.count }.by(1).and change { Reply.count }.by(-1)

    new_post = Post.last

    expect(post.replies.count).to eq(5)
    expect(new_post.replies.count).to eq(4)
    expect(other_post.replies.count).to eq(10)
  end

  it "regenerates both posts' flat views" do
    post = create(:post)
    create(:reply, post: post, content: 'stays in the old post')
    split_at = create(:reply, post: post, content: 'starts the new post')
    create(:reply, post: post, content: 'moves to the new post')
    $redis.del(GenerateFlatPostJob.lock_key(post.id))
    GenerateFlatPostJob.perform_now(post.id)
    expect(post.flat_post.reload.content).to include('moves to the new post')
    clear_enqueued_jobs

    perform_enqueued_jobs(only: GenerateFlatPostJob) do
      SplitPostJob.perform_now(split_at.id, title)
    end

    new_post = Post.last
    expect(post.flat_post.reload.content).to include('stays in the old post')
    expect(post.flat_post.content).not_to include('moves to the new post')
    expect(new_post.flat_post.reload.content).to include('moves to the new post')
  end
end
