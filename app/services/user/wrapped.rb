# frozen_string_literal: true
# A user's year on the site: how much they wrote, where, with whom and as whom.
# Counts only posts and replies the viewer can see, and buckets dates in the user's own time zone.
class User::Wrapped
  FIRST_YEAR = 2013
  TOP = 5
  WORDS_PER_MINUTE = 250
  NOVEL_WORDS = 90_000

  # Personas, strongest match first. Each threshold sits near the 90th percentile of authors in a December 2026
  # sample of public replies (36k replies by 130 authors in 353 threads): there the median reply was 27 words,
  # the median author averaged 47 words a reply and wrote as 8 characters, and a quarter of replies came within
  # 4 minutes of the one before.
  PERSONAS = {
    speedster: 'Fast replies',
    novelist: 'Long replies',
    ensemble: 'Large cast',
    devotee: 'One character',
    night_owl: 'Night writing',
    ritualist: 'Daily writing',
    butterfly: 'Many co-authors',
    rapid_fire: 'Short replies',
  }.freeze
  PERSONA_MIN_REPLIES = 30

  attr_reader :user, :year

  def self.years
    (FIRST_YEAR..Time.zone.now.year).to_a.reverse
  end

  def initialize(user, year, viewer:)
    @user = user
    @year = year
    @viewer = viewer
    @zone = ActiveSupport::TimeZone[user.timezone.to_s] || Time.zone
    @range = @zone.local(year).all_year
  end

  def replies
    @replies ||= Reply.where(user_id: user.id, created_at: @range).visible_to(@viewer)
  end

  def posts
    @posts ||= Post.where(user_id: user.id, created_at: @range).visible_to(@viewer)
  end

  def empty?
    reply_count.zero? && post_count.zero?
  end

  def reply_count
    @reply_count ||= replies.count
  end

  def post_count
    @post_count ||= posts.count
  end

  def thread_count
    post_ids.size
  end

  def word_count
    post_words.values.sum + reply_words.values.sum
  end

  # how long it would take to read everything the user wrote this year
  def reading_minutes
    word_count / WORDS_PER_MINUTE
  end

  def novels
    word_count.fdiv(NOVEL_WORDS)
  end

  # The share of this year's writers, by reply words, who wrote at least as much as this user ("top 3%").
  # Ranks only posts every viewer of the page can see (public ones, plus registered-only ones for
  # logged-in viewers), so the rank does not reveal how much the user wrote where the viewer cannot read.
  def top_percent
    privacies = rank_privacies
    totals = self.class.reply_word_totals(year, privacies)
    mine = Reply.joins(:post).where(user_id: user.id, created_at: utc_range, posts: { privacy: privacies }).sum(:word_count)
    return if mine.zero? || totals.empty?
    at_least = totals.size - totals.bsearch_index { |total| total >= mine }.to_i
    [(at_least * 100.0 / totals.size).ceil, 100].min
  end

  # sorted per-user reply word totals for the year, shared by every page view
  def self.reply_word_totals(year, privacies)
    Rails.cache.fetch(['wrapped', 'reply_word_totals', year, privacies.sort], expires_in: 12.hours) do
      Reply.joins(:post)
        .where(created_at: Time.utc(year).all_year, posts: { privacy: privacies })
        .group('replies.user_id')
        .sum(:word_count)
        .values.select(&:positive?).sort
    end
  end

  def average_reply_words
    return 0 if reply_count.zero?
    reply_words.values.sum.fdiv(reply_count).round
  end

  # Median minutes between someone else's reply and this user's next one in the same thread
  def median_turnaround
    return @median_turnaround if defined?(@median_turnaround)
    @median_turnaround = replies
      .joins('INNER JOIN replies previous ON previous.post_id = replies.post_id AND previous.reply_order = replies.reply_order - 1')
      .where('previous.user_id != replies.user_id')
      .pick(Arel.sql('percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM replies.created_at - previous.created_at)) / 60'))
      &.to_f&.round
  end

  # The persona this year's writing matches best, as a hash with :key, :name and :detail (the number behind it);
  # nil if none matches
  def persona
    return @persona if defined?(@persona)
    return @persona = nil if reply_count < PERSONA_MIN_REPLIES
    scores = persona_scores.select { |_key, score| score >= 1 }
    key = scores.max_by { |k, score| [score, -PERSONAS.keys.index(k)] }&.first
    @persona = key && { key: key, name: PERSONAS[key], detail: persona_detail(key) }
  end

  # the median reply length across the site this year, over the same posts as #top_percent
  def site_median_reply_words
    privacies = rank_privacies
    Rails.cache.fetch(['wrapped', 'median_reply_words', year, privacies.sort], expires_in: 12.hours) do
      Reply.joins(:post)
        .where(created_at: utc_range, posts: { privacy: privacies })
        .where.not(word_count: nil)
        .pick(Arel.sql('percentile_cont(0.5) WITHIN GROUP (ORDER BY replies.word_count)'))
        &.to_f&.round
    end
  end

  # [[Post, words written in it this year]], most words first
  def top_posts
    words = post_words.merge(reply_words) { |_id, a, b| a + b }
    ranked(words, Post.where(id: words.keys))
  end

  # [[Character, posts and replies written as them]]
  def top_characters
    counts = merged_counts(:character_id)
    ranked(counts, Character.where(id: counts.keys))
  end

  # [[Icon, times used]]
  def top_icons
    counts = merged_counts(:icon_id)
    ranked(counts, Icon.where(id: counts.keys))
  end

  # [[Board, posts and replies written there]]
  def top_boards
    counts = merged_counts(:board_id, reply_column: 'posts.board_id')
    ranked(counts, Board.where(id: counts.keys))
  end

  # [[User, threads shared this year]]: the other authors who replied in the threads this user wrote in
  def top_coauthors
    counts = Reply.where(post_id: post_ids, created_at: @range)
      .where.not(user_id: user.id)
      .group(:user_id)
      .distinct
      .count(:post_id)
    ranked(counts, User.active.where(id: counts.keys))
  end

  # the user's longest reply this year
  def longest_reply
    return @longest_reply if defined?(@longest_reply)
    @longest_reply = replies.where.not(word_count: nil).order(word_count: :desc, id: :asc).first
  end

  # { 1 => count, ..., 12 => count }
  def by_month
    counts = timestamps.map(&:month).tally
    (1..12).index_with { |month| counts.fetch(month, 0) }
  end

  # [Date, count] of the day with the most posts and replies
  def busiest_day
    timestamps.map(&:to_date).tally.max_by { |date, count| [count, -date.jd] }
  end

  # the name of the weekday with the most posts and replies
  def favorite_weekday
    day = timestamps.map(&:wday).tally.max_by { |wday, count| [count, -wday] }&.first
    day && Date::DAYNAMES[day]
  end

  # the hour (0-23) with the most posts and replies
  def favorite_hour
    timestamps.map(&:hour).tally.max_by { |hour, count| [count, -hour] }&.first
  end

  # the most consecutive days with at least one post or reply
  def longest_streak
    dates = timestamps.map(&:to_date).uniq.sort
    dates.slice_when { |a, b| b != a + 1 }.map(&:size).max.to_i
  end

  private

  # how far past its threshold each persona is (1 = just there)
  def persona_scores
    characters = merged_counts(:character_id)
    scores = {
      novelist: average_reply_words / 100.0,
      ensemble: characters.size / 30.0,
      devotee: characters.empty? ? 0 : (characters.values.max.fdiv(timestamps.size) / 0.95),
      night_owl: night_share / 0.25,
      ritualist: longest_streak / 30.0,
      butterfly: top_coauthors_count / 8.0,
      rapid_fire: reply_count >= 300 && average_reply_words.positive? ? 25.0 / average_reply_words : 0,
    }
    scores[:speedster] = 4.0 / [median_turnaround, 1].max if median_turnaround
    scores
  end

  def persona_detail(key)
    case key
      when :speedster then "Half of the replies came within #{pluralize(median_turnaround, 'minute')} of a co-author's."
      when :novelist then "Replies averaged #{average_reply_words} words."
      when :ensemble then "Wrote as #{merged_counts(:character_id).size} characters."
      when :devotee
        character, count = top_characters.first
        "#{(count * 100.0 / timestamps.size).round}% of posts and replies were as #{character.name}."
      when :night_owl then "#{(night_share * 100).round}% of posts and replies were written between midnight and 5 AM."
      when :ritualist then "Wrote on #{longest_streak} days in a row."
      when :butterfly then "Shared threads with #{top_coauthors_count} other authors."
      when :rapid_fire then "#{reply_count} replies, averaging #{average_reply_words} words."
    end
  end

  def pluralize(count, word)
    ActionController::Base.helpers.pluralize(count, word)
  end

  def night_share
    timestamps.count { |t| t.hour < 5 }.fdiv(timestamps.size)
  end

  def top_coauthors_count
    @top_coauthors_count ||= Reply.where(post_id: post_ids, created_at: @range).where.not(user_id: user.id).distinct.count(:user_id)
  end

  def rank_privacies
    @viewer ? ['public', 'registered'] : ['public']
  end

  # the rank is cached for everyone, so it buckets by UTC year
  def utc_range
    Time.utc(year).all_year
  end

  def post_ids
    @post_ids ||= (posts.pluck(:id) + replies.distinct.pluck(:post_id)).uniq
  end

  def timestamps
    @timestamps ||= (posts.pluck(:created_at) + replies.pluck(:created_at)).map { |t| t.in_time_zone(@zone) }
  end

  def post_words
    @post_words ||= posts.select(:id, :content).to_h { |post| [post.id, post.computed_word_count] }
  end

  # words per post id; counts any reply without a cached word count on the fly
  def reply_words
    @reply_words ||= begin
      words = replies.where.not(word_count: nil).group(:post_id).sum(:word_count)
      replies.where(word_count: nil).select(:id, :post_id, :content).each do |reply|
        words[reply.post_id] = words.fetch(reply.post_id, 0) + reply.computed_word_count
      end
      words
    end
  end

  def merged_counts(column, reply_column: column)
    reply_scope = reply_column == column ? replies : replies.joins(:post)
    from_replies = reply_scope.where.not(reply_column => nil).group(reply_column).count
    from_posts = posts.where.not(column => nil).group(column).count
    from_posts.merge(from_replies) { |_id, a, b| a + b }
  end

  def ranked(counts, records)
    by_id = records.index_by(&:id)
    counts.filter_map { |id, count| [by_id[id], count] if by_id[id] && count.positive? }
      .sort_by { |record, count| [-count, record.id] }
      .first(TOP)
  end
end
