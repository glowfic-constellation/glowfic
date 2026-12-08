# frozen_string_literal: true
class ApplicationController < ActionController::Base
  include Authentication::Web

  # Postgres's built-in english tsearch dictionary (tsearch_data/english.stop).
  POSTGRES_ENGLISH_STOP_WORDS = Set.new(%w[
    i me my myself we our ours ourselves you your yours yourself yourselves
    he him his himself she her hers herself it its itself they them their
    theirs themselves what which who whom this that these those am is are
    was were be been being have has had having do does did doing a an the
    and but if or because as until while of at by for with about against
    between into through during before after above below to from up down in
    out on off over under again further then once here there when where why
    how all any both each few more most other some such no nor not only own
    same so than too very s t can will just don should now
  ]).freeze

  rescue_from ActionController::InvalidAuthenticityToken, with: :handle_invalid_token

  before_action :check_tos
  before_action :check_permanent_user
  before_action :record_logged_in
  before_action :show_password_warning
  before_action :require_glowfic_domain
  before_action :set_login_gon
  before_action :check_forced_logout
  around_action :set_timezone
  around_action :set_locale
  after_action :store_location

  protected

  # Runs after check_permanent_user, so "remember me" users count as logged in.
  def record_logged_in
    NewRelic::Agent.add_custom_attributes(logged_in: logged_in?) if defined?(NewRelic::Agent)
  end

  # Names (never values) of the search filters this request used, sorted and comma-separated, e.g. "author_id,sort".
  def used_search_filters(names)
    names.select { |name| params[name].present? }.map(&:to_s).sort.join(',')
  end

  # Records the shape of a search on its New Relic transaction (which filters, which page; not what was searched for),
  # so slow searches can be told apart by kind. New Relic doesn't record query strings.
  def record_search_shape(filters)
    NewRelic::Agent.add_custom_attributes(search_filters: filters, search_page: page.to_i) if defined?(NewRelic::Agent)
  end

  # Words of a full-text search that Postgres drops as too common, so the search page can say so (a search made only of
  # them matches nothing). Quotes and other punctuation around a word don't count: "can do" drops both words.
  def detect_pruned_words(query)
    words = query.split(/\s+/).map { |word| word.gsub(/\A[^[:alnum:]]+|[^[:alnum:]]+\z/, '') }.compact_blank
    pruned_words = words.select { |word| POSTGRES_ENGLISH_STOP_WORDS.include?(word.downcase) }
    { pruned_words: pruned_words, all_pruned: pruned_words.length == words.length && words.any? }
  end

  def login_required
    return if logged_in?
    flash[:error] = "You must be logged in to view that page."
    redirect_to root_path
  end

  def logout_required
    return unless logged_in?
    flash[:error] = "You are already logged in."
    redirect_to continuities_path
  end

  def handle_invalid_token
    flash[:error] = 'Oops, looks like your session expired! Please try another tab or log in again to resume glowficcing.'
    flash[:error] += ' If you were writing a reply, it has been cached for your next page load.'
    session[:attempted_reply] = params[:reply] if params[:reply].present?
    redirect_to root_path
  end

  def use_javascript(js)
    @javascripts ||= []
    @javascripts << js
  end

  VALID_PAGES = ['last', 'unread']
  # keeps OFFSET and page arithmetic inside Postgres' integer range for absurd ?page= values
  MAX_PAGE = 1_000_000_000
  def page(allow_special: false)
    return @page if @page
    return (@page = 1) unless params[:page]
    @page = params[:page].to_s
    return @page if allow_special && VALID_PAGES.include?(@page)
    @page = @page.to_i
    return @page = [@page, MAX_PAGE].min if @page > 0
    flash.now[:error] = "Page not recognized, defaulting to page 1."
    @page = 1
  end
  helper_method :page

  attr_writer :page

  MAX_PER_PAGE = 100

  # Page size from ?per_page ('all' means the maximum), else the user's setting, else 25.
  def per_page
    @per_page ||= parse_per_page(preferred: current_user.try(:per_page), default: 25)
  end
  helper_method :per_page

  # Galleries and their icons ignore the user's per-page setting (it's for posts) and show the maximum by default.
  # Sets @per_page too, so the per_page helper the views use agrees with it.
  def icons_per_page
    @per_page = parse_per_page(default: MAX_PER_PAGE)
  end

  def parse_per_page(default:, preferred: nil)
    per = params[:per_page].to_s.presence || preferred || default
    per = MAX_PER_PAGE if per.to_s == 'all' || per.to_i > MAX_PER_PAGE
    per = default if per.to_i < 1
    per.to_i
  end

  def page_view
    return @view if @view
    if logged_in?
      @view = params[:view] || current_user.default_view
    else
      @view = session[:view] = params[:view] || session[:view] || 'icon'
    end
  end
  helper_method :page_view

  def tos_skippable?
    return true if Rails.env.test? && params[:force_tos].nil?
    return true unless standard_request?
    return true if params[:tos_check].present?
    return true if ['about', 'sessions', 'password_resets'].include?(params[:controller])
    return true if params[:controller] == 'users' && params[:action] == 'new'

    tos_version = logged_in? ? current_user.tos_version : cookies[:accepted_tos]
    tos_version.to_i >= User::CURRENT_TOS_VERSION
  end
  helper_method :tos_skippable?

  def posts_from_relation(relation, no_tests: true, with_pagination: true, select: '', max: false, with_unread: false, show_blocked: false)
    posts = posts_relation_filter(relation, no_tests: no_tests, show_blocked: show_blocked)
    # DISTINCT only matters when the incoming relation has joins that could
    # multiply post rows. The bare relation only adds where-clauses, so for
    # the common case (boards/show, posts/index, owed, hidden) we can skip
    # the DISTINCT and use a plain COUNT, which PG can answer from the index.
    count_target = (posts.joins_values + posts.left_outer_joins_values).any? ? 'DISTINCT posts.id' : :all
    posts_count = posts.except(:select, :order, :group).count(count_target)
    # A reply count in the select list is evaluated for every row skipped by OFFSET, so on paginated
    # lists it is loaded for the page's posts only, after the page query (see #attach_reply_counts).
    posts = posts_list_relation(posts, select: select, max: max, reply_count: !with_pagination)
    posts = posts.paginate(page: page, total_entries: posts_count) if with_pagination
    attach_reply_counts(posts) if with_pagination
    calculate_view_status(posts, with_unread: with_unread) if logged_in?
    posts
  end

  def attach_reply_counts(posts)
    loaded = posts.to_a
    counts = Reply.where(post_id: loaded.map(&:id)).group(:post_id).count
    loaded.each { |post| post.reply_count = counts.fetch(post.id, 0) }
  end
  helper_method :posts_from_relation

  def posts_relation_filter(posts, no_tests: true, show_blocked: false)
    posts = posts.where.not(id: current_user.hidden_posts) if logged_in? && !show_blocked
    posts = posts.no_tests if no_tests
    posts.visible_to(current_user)
  end

  def posts_list_relation(relation, select: '', max: false, reply_count: true)
    select = if max
      <<~SQL.squish
        posts.*,
        max(boards.name) as board_name,
        max(users.username) as last_user_name,
        bool_or(users.deleted) as last_user_deleted,
        max(board_sections.name) as section_name,
        max(board_sections.section_order) as board_section_order
        #{select}
      SQL
    else
      <<~SQL.squish
        posts.*,
        boards.name as board_name,
        users.username as last_user_name,
        users.deleted as last_user_deleted,
        board_sections.name as section_name,
        board_sections.section_order as board_section_order
        #{select}
      SQL
    end

    relation = relation
      .select(select)
      .joins(:board)
      .left_joins(:section)
      .joins(:last_user)
      .includes(:authors)
      .with_has_content_warnings
    reply_count ? relation.with_reply_count : relation
  end

  def calculate_view_status(posts, with_unread: false)
    post_views = Post::View.where(user_id: current_user.id).where.not(read_at: nil)
    # only the posts on this page: a heavy reader has opened thousands
    opened_posts = post_views.where(post_id: posts.map(&:id)).select([:post_id, :read_at]).to_a
    @opened_ids = (@opened_ids || []) | opened_posts.map(&:post_id)

    unread_views = opened_posts.select do |view|
      post = posts.detect { |p| p.id == view.post_id }
      post && view.read_at < post.tagged_at
    end

    @unread_ids ||= []
    @unread_ids += unread_views.map(&:post_id)

    return unless with_unread

    @unread_counts = Reply.where(post_id: @unread_ids).joins('INNER JOIN post_views ON replies.post_id = post_views.post_id')
    @unread_counts = @unread_counts.where(post_views: { user_id: current_user.id })
    @unread_counts = @unread_counts.where('replies.created_at > post_views.read_at').group(:post_id).count
  end

  def calculate_reply_bookmarks(replies)
    @reply_bookmarks = {}
    return unless logged_in?
    @reply_bookmarks = Bookmark.where(user_id: current_user.id, type: "reply_bookmark", reply_id: replies.map(&:id)).pluck(
      :reply_id, :id,
    ).to_h
  end

  attr_reader :unread_ids, :opened_ids, :unread_counts
  # unread_ids and unread_counts do not necessarily include fully unread posts
  helper_method :unread_ids, :opened_ids, :unread_counts

  def generate_short(msg)
    short_msg = Glowfic::Sanitizers.full(msg) # strip all tags, replacing appropriately with spaces
    return short_msg if short_msg.length <= 75
    short_msg[0...73] + '…' # make the absolute max length 75 characters
  end
  helper_method :generate_short

  def readonly_forbidden
    return unless logged_in?
    return unless current_user.read_only?
    flash[:error] = "This feature is not available to read-only accounts."
    redirect_to continuities_path
  end

  private

  def check_forced_logout
    return unless logged_in?
    return unless current_user.suspended? || current_user.deleted?
    logout
  end

  def show_password_warning
    return unless logged_in?
    return unless current_user.salt_uuid.nil?
    logout
    flash.now[:error] = "Because Marri accidentally made passwords a bit too secure, you must log back in to continue using the site."
  end

  def store_location
    return unless standard_request?
    session[:previous_url] = request.fullpath
  end

  def set_login_gon
    gon.logged_in = logged_in?
    gon.api_token = session[:api_token]["value"] if logged_in?
  end

  # Feeds the editor's language controls: the languages a passage can be marked up as,
  # and the one this user writes in, which is what the controls start on.
  def setup_editor_language_gon
    gon.content_languages = Glowfic::Locales.content_options.map { |name, code| { title: name, code: code } }
    gon.writing_language = current_user&.writing_language || Glowfic::Locales::DEFAULT
    gon.preferred_languages = current_user&.preferred_languages || []
  end

  def set_timezone(&)
    return yield unless logged_in?
    return yield unless current_user.timezone
    Time.use_zone(current_user.timezone, &)
  end

  # Picks the interface language for this request: an explicit ?locale= (so a link can
  # be shared in a given language), then the logged-in user's setting, then whatever the
  # browser asks for, then English. Only languages the interface is actually translated
  # into are considered.
  def set_locale(&)
    I18n.with_locale(requested_locale, &)
  end

  def requested_locale
    candidates = [params[:locale], current_user&.ui_locale, *accepted_locales]
    candidates.find { |candidate| supported_locale?(candidate) } || Glowfic::Locales::DEFAULT
  end

  def supported_locale?(candidate)
    return false if candidate.blank?
    Glowfic::Locales.ui_codes.include?(candidate.to_s)
  end

  # Accept-Language, best-quality first. Region subtags are dropped ("es-MX" counts as a
  # request for "es"), since the interface is translated per language, not per region.
  def accepted_locales
    header = request.env['HTTP_ACCEPT_LANGUAGE']
    return [] if header.blank?

    ranked = header.split(',').each_with_index.filter_map do |part, index|
      tag, quality = part.split(';q=')
      tag = Glowfic::Locales.base_code(tag.to_s.strip)
      # A tag with no ;q= has quality 1; index breaks ties so equal-quality tags keep
      # the order the browser listed them in (sort_by isn't stable).
      [tag, quality.nil? ? 1.0 : quality.to_f, index] if tag
    end
    ranked.sort_by { |_tag, quality, index| [-quality, index] }.map(&:first)
  end

  def require_glowfic_domain
    return unless Rails.env.production? || params[:force_domain] # for testability
    return unless standard_request?
    return if request.host.match?(/(^|\.)glowfic\.com$/)
    return if request.host.match?(/(^|\.)glowfic-staging\.herokuapp\.com$/)
    glowfic_url = root_url(host: ENV.fetch('DOMAIN_NAME'), protocol: 'https')[0...-1] + request.fullpath # strip double slash
    redirect_to glowfic_url, status: :moved_permanently, allow_other_host: true
  end

  def check_tos
    return if tos_skippable?

    store_location
    @page_title = 'Accept the TOS'
    render 'about/accept_tos' and return if logged_in?
    use_javascript('accept_tos')
  end

  def standard_request?
    request.get? && !request.xhr?
  end

  def render_errors(model, action:, now: false, class_name: nil, msg: nil, err: nil)
    class_name ||= model.class.name.underscore.humanize
    msg ||= "#{class_name} could not be #{action}"
    if model.errors.present?
      msg = {
        message: msg + " because of the following problems:",
        array: model.errors.full_messages,
      }
    else
      log_error(err) if err
      msg += '.'
    end

    if now
      flash.now[:error] = msg
    else
      flash[:error] = msg
    end
  end

  def log_error(exception)
    data = {
      response_status: params[:response_status],
      response_body: params[:response_body],
      response_text: params[:response_text],
      user_id: current_user.try(:id),
    }
    ExceptionNotifier.notify_exception(exception, data: data)
  end
end
