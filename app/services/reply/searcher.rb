# frozen_string_literal: true
class Reply::Searcher < Generic::Searcher
  attr_reader :users, :characters, :templates, :boards, :exclude_boards, :sorted_by_date

  # Ranking by relevance costs time proportional to the number of matching replies: measured in production
  # (2026-11), about 1.6 s for 42k matches, 2.2 s for 35k and 2.4 s for 40k, and over 10 s for 250k. Searches the
  # planner expects to match more than this many are sorted newest first, keeping the ranked search to roughly 5 s.
  COMMON_TERM_ROW_ESTIMATE = 70_000

  # include_posts: content searches also return matching first posts (Post objects) alongside replies; the HTML search
  # page asks for this, the API (which returns replies only) doesn't.
  def initialize(search=Reply.unscoped, current_user: nil, post: nil, include_posts: false)
    @current_user = current_user
    @post = post
    @include_posts = include_posts
    super(search)
  end

  def setup(params)
    if @post&.visible_to?(@current_user)
      @users = @post.authors.active
      char_ids = @post.replies.select(:character_id).distinct.pluck(:character_id) + [@post.character_id]
      @characters = Character.where(id: char_ids).ordered
      @templates = Template.where(id: @characters.map(&:template_id).uniq.compact).ordered
      @boards = [@post.board]
    elsif @post.nil?
      @users = User.active.full.where(id: params[:author_id]) if params[:author_id].present?
      @characters = Character.where(id: params[:character_id]) if params[:character_id].present?
      @templates = Template.ordered.limit(25)
      @boards = Board.where(id: params[:board_id]) if params[:board_id].present?
      @exclude_boards = Board.where(id: params[:exclude_board_ids]) if params[:exclude_board_ids].present?
    end
  end

  def search(params, page: 1)
    @query = params[:subj_content].presence
    filter_templates(params[:template_id], params[:author_id])
    # Estimated before the other filters, which don't make ranking the matches any cheaper
    @sorted_by_date = estimated_matches(written_by(@search_results, params).search_content_newest_first(@query)) > COMMON_TERM_ROW_ESTIMATE if @query

    replies = matching(@search_results, params)
    @search_results = if @include_posts && @query
      search_with_first_posts(replies, matching(Post.all, params), params, page)
    else
      replies = replies.with_pg_search_highlight if @query
      sort_results(with_display_columns(replies.includes(:post), params), params[:sort]).paginate(page: page)
    end
  end

  private

  # These work on replies and on posts, so that a search for both filters them the same way

  def matching(writings, params)
    writings = written_by(writings, params)
    if params[:template_id].present? && @templates.first
      character_ids = Character.where(template_id: @templates.first.id).pluck(:id)
      writings = writings.where(character_id: character_ids)
    end
    writings = in_threads(writings, params)
    writings = with_content(writings) if @query
    writings.visible_to(@current_user)
  end

  def written_by(writings, params)
    writings = writings.where(user_id: params[:author_id]) if params[:author_id].present?
    writings = writings.where(character_id: params[:character_id]) if params[:character_id].present?
    writings = writings.where(icon_id: params[:icon_id]) if params[:icon_id].present?
    writings
  end

  def in_threads(writings, params)
    thread_id = writings.klass == Post ? :id : :post_id
    if @post
      writings = writings.where(thread_id => @post.id)
    else
      # Subqueries instead of pluck+IN so PG can use a hash/index join on
      # board_id rather than serializing a thousands-long id list and
      # falling off the index. Has caused statement_timeout in production.
      writings = writings.where(thread_id => Post.where(board_id: params[:board_id]).select(:id)) if params[:board_id].present?
      writings = writings.where.not(thread_id => Post.where(board_id: params[:exclude_board_ids]).select(:id)) if params[:exclude_board_ids].present?
    end
    writings = writings.where.not(thread_id => @current_user.hidden_posts) unless @current_user.nil? || params[:show_blocked]
    writings
  end

  def with_content(writings)
    writings = @sorted_by_date ? writings.search_content_newest_first(@query) : writings.search_content(@query)
    exact_phrases = @query.scan(/"([^"]*)"/).map { |phrase| phrase.first.strip }.compact_blank
    exact_phrases.inject(writings) { |found, phrase| found.where("#{writings.table_name}.content ILIKE ?", "%#{phrase}%") }
  end

  def with_display_columns(writings, params)
    writings = writings
      .select("#{writings.table_name}.*, characters.name, characters.screenname, users.username, users.deleted as user_deleted")
      .joins(:user)
      .left_outer_joins(:character)
    return writings if params[:condensed]
    writings.select('icons.keyword, icons.url').left_outer_joins(:icon)
  end

  # The planner's row estimate for the relation, without running it (the index lookup alone can take seconds
  # for a very common word).
  def estimated_matches(relation)
    plan = JSON.parse(relation.connection.select_value("EXPLAIN (FORMAT JSON) #{relation.to_sql}"))
    plan.first.dig('Plan', 'Plan Rows').to_i
  end

  # The default order of a content search is its rank, set by pg_search
  def sort_results(writings, sort)
    case sort
      when 'created_new' then writings.reorder(created_at: :desc)
      when 'created_old' then writings.reorder(created_at: :asc)
      else writings.order(created_at: :desc)
    end
  end

  def filter_templates(template_id, user_id)
    if template_id.present?
      @templates = Template.where(id: template_id)
    elsif user_id.present?
      @templates = @templates.where(user_id: user_id)
    end
  end

  # Finds the page's ids in both tables with one query, then loads those replies and posts to display
  def search_with_first_posts(replies, posts, params, page)
    found = [replies, posts].map do |writings|
      rank = @sorted_by_date ? '0' : "#{PgSearch::Configuration.alias(writings.table_name)}.rank"
      writings.reorder(nil).select("'#{writings.klass}' AS kind", :id, :created_at, "#{rank} AS rank").arel
    end
    ids = Reply.unscoped.from(found.first.union(:all, found.last).as('replies'))
    ids = sort_results(ids.order(rank: :desc), params[:sort]).order(:kind, id: :desc).paginate(page: page)

    rows = ids.pluck(:kind, :id)
    loaded = [Reply.includes(:post), Post.all].flat_map do |writings|
      page_ids = rows.filter_map { |kind, id| id if kind == writings.klass.name }
      with_display_columns(writings.search_content(@query).with_pg_search_highlight.where(id: page_ids), params).to_a
    end
    loaded = loaded.index_by { |writing| [writing.class.name, writing.id] }
    WillPaginate::Collection.create(ids.current_page, ids.per_page, ids.total_entries) { |pager| pager.replace(loaded.values_at(*rows)) }
  end
end
