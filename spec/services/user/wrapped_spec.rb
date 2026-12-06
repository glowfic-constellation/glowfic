RSpec.describe User::Wrapped do
  let(:user) { create(:user, timezone: 'UTC') }
  let(:coauthor) { create(:user, timezone: 'UTC') }
  let(:wrapped) { User::Wrapped.new(user, 2025, viewer: user) }

  def at(time, &)
    Timecop.freeze(Time.utc(*time), &)
  end

  describe 'counts' do
    let!(:post) { at([2025, 3, 1, 12]) { create(:post, user: coauthor) } }

    before(:each) do
      at([2025, 3, 1, 13]) { create(:reply, post: post, user: user, content: 'one two three') }
      at([2025, 3, 2, 13]) { create(:reply, post: post, user: user, content: 'one two') }
      at([2024, 12, 31, 13]) { create(:reply, post: post, user: user, content: 'last year') }
      at([2025, 4, 1, 12]) { create(:post, user: user, content: 'a b c d') }
    end

    it 'counts the year only' do
      expect(wrapped.reply_count).to eq(2)
      expect(wrapped.post_count).to eq(1)
      expect(wrapped.thread_count).to eq(2)
      expect(wrapped.word_count).to eq(9)
      expect(wrapped).not_to be_empty
    end

    it 'finds the rhythm' do
      expect(wrapped.by_month).to include(3 => 2, 4 => 1, 5 => 0)
      expect(wrapped.longest_streak).to eq(2)
      expect(wrapped.busiest_day.first).to eq(Date.new(2025, 3, 1))
      expect(wrapped.favorite_hour).to eq(13)
    end

    it 'ranks threads and co-authors' do
      expect(wrapped.top_posts.first).to eq([post, 5])
      expect(wrapped.top_coauthors).to eq([])
      at([2025, 3, 1, 14]) { create(:reply, post: post, user: coauthor) }
      expect(User::Wrapped.new(user, 2025, viewer: user).top_coauthors).to eq([[coauthor, 1]])
    end

    it 'finds the longest reply' do
      expect(wrapped.longest_reply.word_count).to eq(3)
    end

    it 'is empty in other years' do
      expect(User::Wrapped.new(user, 2023, viewer: user)).to be_empty
    end
  end

  describe 'visibility' do
    let(:private_post) { at([2025, 5, 1]) { create(:post, user: user, privacy: :private) } }

    before(:each) { at([2025, 5, 2]) { create(:reply, post: private_post, user: user, content: 'secret words') } }

    it 'counts private posts for the author' do
      expect(wrapped.reply_count).to eq(1)
      expect(wrapped.post_count).to eq(1)
    end

    it 'hides private posts from others' do
      other = User::Wrapped.new(user, 2025, viewer: create(:user))
      expect(other).to be_empty
      expect(other.word_count).to eq(0)
      expect(User::Wrapped.new(user, 2025, viewer: nil)).to be_empty
    end

    it 'leaves private posts out of the rank' do
      expect(User::Wrapped.new(user, 2025, viewer: create(:user)).top_percent).to be_nil
    end
  end

  describe '#top_characters and #top_icons' do
    it 'merges posts and replies' do
      character = create(:character, user: user)
      icon = create(:icon, user: user)
      other = create(:character, user: user)
      post = at([2025, 6, 1]) { create(:post, user: user, character: character, icon: icon) }
      at([2025, 6, 2]) { create(:reply, post: post, user: user, character: character) }
      at([2025, 6, 3]) { create(:reply, post: post, user: user, character: other, icon: icon) }

      expect(wrapped.top_characters).to eq([[character, 2], [other, 1]])
      expect(wrapped.top_icons).to eq([[icon, 2]])
      expect(wrapped.top_boards).to eq([[post.board, 3]])
    end
  end

  describe '#top_percent' do
    before(:each) { Rails.cache.clear }

    it 'ranks by words in public and registered posts' do
      post = at([2025, 1, 1]) { create(:post, privacy: :public) }
      others = create_list(:user, 3)
      at([2025, 1, 2]) do
        create(:reply, post: post, user: user, content: 'a ' * 50)
        others.each_with_index { |other, i| create(:reply, post: post, user: other, content: 'b ' * (i + 1)) }
      end
      expect(wrapped.top_percent).to eq(25)
      expect(User::Wrapped.new(others.first, 2025, viewer: nil).top_percent).to eq(100)
    end
  end

  describe '#median_turnaround' do
    it 'measures from the previous reply by someone else' do
      post = at([2025, 2, 1]) { create(:post, user: coauthor) }
      at([2025, 2, 1, 10, 0]) { create(:reply, post: post, user: coauthor) }
      at([2025, 2, 1, 10, 6]) { create(:reply, post: post, user: user) }
      at([2025, 2, 1, 10, 7]) { create(:reply, post: post, user: user) }
      at([2025, 2, 1, 11, 0]) { create(:reply, post: post, user: coauthor) }
      at([2025, 2, 1, 11, 10]) { create(:reply, post: post, user: user) }
      expect(wrapped.median_turnaround).to eq(8)
    end
  end

  describe '#persona' do
    it 'needs enough replies' do
      post = at([2025, 2, 1]) { create(:post, user: user) }
      at([2025, 2, 1, 2]) { create_list(:reply, 3, post: post, user: user) }
      expect(wrapped.persona).to be_nil
    end

    it 'spots a night owl' do
      post = at([2025, 2, 1]) { create(:post, user: user) }
      at([2025, 2, 1, 2]) { create_list(:reply, User::Wrapped::PERSONA_MIN_REPLIES, post: post, user: user) }
      expect(wrapped.persona[:key]).to eq(:night_owl)
    end

    it 'spots a novelist' do
      post = at([2025, 2, 1, 15]) { create(:post, user: user) }
      at([2025, 2, 1, 15]) do
        User::Wrapped::PERSONA_MIN_REPLIES.times { create(:reply, post: post, user: user, content: 'word ' * 200) }
      end
      expect(wrapped.persona[:key]).to eq(:novelist)
      expect(wrapped.persona[:name]).to eq('Long replies')
      expect(wrapped.persona[:detail]).to eq('Replies averaged 200 words.')
    end
  end
end
