RSpec.describe Post::Author do
  describe "validations" do
    it 'succeeds' do
      expect(create(:post_author)).to be_valid
    end

    it 'suceeds with multiple posts and one user' do
      user = create(:user)
      post1 = create(:post)
      post2 = create(:post)
      create(:post_author, user: user, post: post1)
      second = build(:post_author, user: user, post: post2)
      expect(second).to be_valid
      expect {
        second.save!
      }.not_to raise_error
    end

    it 'succeeds with one post and multiple users' do
      user1 = create(:user)
      user2 = create(:user)
      post = create(:post)
      create(:post_author, user: user1, post: post)
      second = build(:post_author, user: user2, post: post)
      expect(second).to be_valid
      expect {
        second.save!
      }.not_to raise_error
    end

    it "should require a user" do
      post_author = build(:post_author, user: nil)
      expect(post_author).not_to be_valid
      post_author.user = create(:user)
      expect(post_author).to be_valid
    end

    it "should require a post" do
      post_author = build(:post_author, post: nil)
      expect(post_author).not_to be_valid
      post_author.post = create(:post)
      expect(post_author).to be_valid
    end

    it "should enforce uniqueness for a specific user and post" do
      user = create(:user)
      post = create(:post)
      create(:post_author, user: user, post: post) # post_author

      new_author = build(:post_author, user: user, post: post)
      expect(new_author).not_to be_valid
      expect {
        new_author.save!
      }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe "cached lists of blocked and hidden posts" do
    let(:user) { create(:user) }
    let(:other) { create(:user) }

    it "shows a user the thread they reply in, though they hide its author" do
      create(:block, blocking_user: user, blocked_user: other, hide_them: :all)
      post = create(:post, user: other)
      expect(user.hidden_posts).to eq([post.id])

      reply = create(:reply, post: post, user: user)
      expect(user.hidden_posts).to be_empty

      reply.destroy!
      expect(user.hidden_posts).to eq([post.id])
    end

    it "shows a user the locked thread they are invited to, though its author blocks them" do
      create(:block, blocking_user: other, blocked_user: user, hide_me: :posts)
      post = create(:post, user: other, authors_locked: true)
      expect(Post.visible_to(user)).to be_empty

      post.unjoined_authors << user
      expect(post.reload).to be_visible_to(user)
      expect(Post.visible_to(user)).to eq([post])

      post.unjoined_authors.destroy(user)
      expect(Post.visible_to(user)).to be_empty
    end
  end
end
