# frozen_string_literal: true
class PostsController < WritableController
  include Taggable

  # Co-authors may edit a post's metadata but not the opening post's own text, character or icon;
  # that is the poster's (or an editing moderator's) to change, as the edit form already reflects.
  CONTENT_PARAMS = %w(content character_id icon_id character_alias_id editor_mode).freeze

  # Post search parameters that change the query, recorded by name for monitoring (see record_search_shape).
  SEARCH_FILTERS = %i(subject abbrev exact board_id exclude_board_ids setting_id completed author_id character_id hide_ignored show_blocked).freeze

  before_action :login_required, except: [:index, :show, :history, :warnings, :confirm_warnings, :search, :stats]
  before_action :readonly_forbidden, only: [:owed]
  before_action :find_model, only: [
    :show, :history, :delete_history, :stats, :warnings, :confirm_warnings, :edit, :update, :destroy, :split, :do_split, :preview_split,
  ]
  before_action :require_edit_permission, only: [:edit, :delete_history, :split, :do_split, :preview_split]
  before_action :require_locked_authorship, only: [:split, :do_split, :preview_split]
  before_action :require_import_permission, only: [:new, :create]
  before_action :require_create_permission, only: [:new, :create]
  before_action :editor_setup, only: [:new, :edit]

  def index
    @posts = Post.ordered
    @posts = @posts.not_ignored_by(current_user) if current_user&.hide_from_all
    @posts = posts_from_relation(@posts, show_blocked: !!params[:show_blocked])
    @page_title = 'Recent Threads'
  end

  def owed
    @show_unread = true
    @hide_quicklinks = true

    @posts = Post.replies_owed_by(current_user, hidden: params[:view] == 'hidden')
    hiatused = @posts.on_hiatus

    if params[:view] == 'hiatused'
      @posts = hiatused
    elsif current_user.hide_hiatused_tags_owed?
      @posts = @posts.not_on_hiatus
      @hiatused_exist = true if hiatused.any?
    end

    @posts = posts_from_relation(@posts.ordered)
    @page_title = 'Replies Owed'
    @page_title = "[#{@posts.count}] Replies Owed" if @posts.any?
    fresh_when(etag: @posts, public: false)
  end

  def unread
    @started = (params[:started] == 'true') || (params[:started].nil? && current_user.unread_opened)
    @posts = Post.unread_by(current_user, opened: @started)
    @posts = posts_from_relation(@posts.ordered, with_unread: true, show_blocked: !!params[:show_blocked])

    @page_title = @started ? 'Opened Threads' : 'Unread Threads'
    use_javascript('posts/unread')
    @hide_quicklinks = true
  end

  def mark
    posts = Post.where(id: params[:marked_ids])
    posts = posts.visible_to(current_user)

    if params[:commit] == "Mark Read"
      posts.each { |post| post.mark_read(current_user) }
      flash[:success] = "#{posts.size} #{'post'.pluralize(posts.size)} marked as read."
    elsif params[:commit] == "Remove from Replies Owed"
      readonly_forbidden and return if current_user.read_only?
      posts.each { |post| post.opt_out_of_owed(current_user) }
      flash[:success] = "#{posts.size} #{'post'.pluralize(posts.size)} removed from replies owed."
      redirect_to owed_posts_path and return
    elsif params[:commit] == "Show in Replies Owed"
      readonly_forbidden and return if current_user.read_only?
      posts.each { |post| post.opt_in_to_owed(current_user) }
      flash[:success] = "#{posts.size} #{'post'.pluralize(posts.size)} added to replies owed."
      redirect_to owed_posts_path and return
    else
      posts.each { |post| post.ignore(current_user) }
      flash[:success] = "#{posts.size} #{'post'.pluralize(posts.size)} hidden from this page."
    end
    redirect_to unread_posts_path
  end

  def hidden
    @hidden_boardviews = BoardView.where(user_id: current_user.id).where(ignored: true).includes(:board)
    hidden_post_ids = Post::View.where(user_id: current_user.id).where(ignored: true).select(:post_id).distinct.pluck(:post_id)
    @hidden_posts = posts_from_relation(Post.where(id: hidden_post_ids).ordered)
    @page_title = 'Hidden Posts & Continuities'
  end

  def unhide
    if params[:unhide_boards].present?
      board_ids = params[:unhide_boards].filter_map(&:to_i).uniq
      views_to_update = BoardView.where(user_id: current_user.id).where(board_id: board_ids)
      views_to_update.each { |view| view.update(ignored: false) }
    end

    if params[:unhide_posts].present?
      post_ids = params[:unhide_posts].filter_map(&:to_i).uniq
      views_to_update = Post::View.where(user_id: current_user.id).where(post_id: post_ids)
      views_to_update.each { |view| view.update(ignored: false) }
    end

    redirect_to hidden_posts_path
  end

  def new
    @post = Post.new(
      character: current_user.active_character,
      user: current_user,
      authors_locked: true,
      editor_mode: Writable.editor_mode_or_nil(current_user.default_editor),
      privacy: current_user.default_privacy,
    )
    @post.board_id = params[:board_id]
    @post.section_id = params[:section_id]
    @post.icon_id = (current_user.active_character ? current_user.active_character.default_icon.try(:id) : current_user.avatar_id)
    @page_title = 'New Post'

    @permitted_authors -= [current_user]
    return unless @post.board&.authors_locked?
    return if @post.board.mega?

    @author_ids = @post.board.writer_ids - [current_user.id]
    @authors_from_board = true
  end

  def create
    import_thread and return if params[:button_import].present?
    preview and return if params[:button_preview].present?

    if (limit_error = unjoined_author_limit_error)
      @post = current_user.posts.new(permitted_params.except(:unjoined_author_ids))
      flash.now[:error] = limit_error
      editor_setup
      @page_title = 'New Post'
      render :new and return
    end

    @post = current_user.posts.new(permitted_params)
    @post.settings = process_tags(Setting, obj_param: :post, id_param: :setting_ids)
    @post.content_warnings = process_tags(ContentWarning, obj_param: :post, id_param: :content_warning_ids)
    @post.labels = process_tags(Label, obj_param: :post, id_param: :label_ids)
    process_npc(@post, permitted_character_params)

    if params[:allow_privacy].blank? && !check_privacy
      flash[:error] = "One or more authors have a stricter default privacy set. Please resubmit if this was intentional."
      @allow_privacy = true
      editor_setup
      @page_title = 'New Post'
      render :new and return
    end

    begin
      @post.save!
    rescue ActiveRecord::RecordInvalid => e
      render_errors(@post, action: 'created', now: true, err: e)

      editor_setup
      @page_title = 'New Post'
      render :new
    else
      flash[:success] = "Post created."
      redirect_to @post
    end
  end

  def show
    if params[:view] == 'flat'
      response.headers['X-Robots-Tag'] = 'noindex'
      render :flat, layout: false
      return
    end
    show_post
  end

  def history
  end

  def delete_history
    audit_ids = @post.associated_audits.where(action: 'destroy').where(auditable_type: 'Reply') # all destroyed replies
    audit_ids = audit_ids.joins('LEFT JOIN replies ON replies.id = audits.auditable_id').where(replies: { id: nil }) # not restored
    audit_ids = audit_ids.group(:auditable_id).pluck(Arel.sql('MAX(audits.id)')) # only most recent per reply
    # `audit_ids` is already restricted to Reply audits above, so this scope
    # cannot change the result today. It is stated anyway: an audit id is only
    # meaningful together with its type, and leaving that to be inferred three
    # lines up is how the bug this fixes was written in the first place.
    @deleted_audits = Audited::Audit.where(id: audit_ids, auditable_type: 'Reply').paginate(per_page: 1, page: page)

    return unless @deleted_audits.present?

    @audit = @deleted_audits.first
    @deleted = Reply.new(@audit.audited_changes)
    @preceding = @post.replies.where('id < ?', @audit.auditable_id).order(id: :desc).limit(2).reverse
    @preceding = [@post] unless @preceding.present?
    @following = @post.replies.where('id > ?', @audit.auditable_id).order(id: :asc).limit(2)
    @audits = {} # set to prevent crashes, but we don't need this calculated, we don't want to display edit history on this page
    @reply_bookmarks = {}
  end

  def stats
    post_location = @post.board.name
    post_location += ' » ' + @post.section.name if @post.section.present?
    post_location += ' » Stats'

    post_description = generate_short(@post.description)
    post_description += ' ('
    post_description += helpers.author_links(@post, linked: false)
    post_description += ')'
    post_description.strip!

    @meta_og = {
      title: @post.subject + ' · ' + post_location,
      description: post_description,
      url: stats_post_url(@post),
    }

    fresh_when(etag: @post, last_modified: @post.updated_at, public: false)
  end

  def edit
  end

  def update
    mark_unread and return if params[:unread].present?
    mark_hidden and return if params[:hidden].present?

    require_edit_permission
    return if performed?

    change_status and return if params[:status].present?
    change_authors_locked and return if params[:authors_locked].present?
    preview and return if params[:button_preview].present?

    if (limit_error = unjoined_author_limit_error)
      flash.now[:error] = limit_error
      editor_setup
      render :edit and return
    end

    @post.assign_attributes(update_params)
    @post.skip_edited = true if params[:minor].present?
    @post.board ||= Board.find_by(id: Board::ID_SANDBOX)
    settings = process_tags(Setting, obj_param: :post, id_param: :setting_ids)
    warnings = process_tags(ContentWarning, obj_param: :post, id_param: :content_warning_ids)
    labels = process_tags(Label, obj_param: :post, id_param: :label_ids)

    is_author = @post.author_ids.include?(current_user.id)
    if current_user.id != @post.user_id && @post.audit_comment.blank? && !is_author
      flash[:error] = "You must provide a reason for your moderator edit."
      editor_setup
      render :edit and return
    end

    begin
      Post.transaction do
        @post.settings = settings
        @post.content_warnings = warnings
        @post.labels = labels
        process_npc(@post, permitted_character_params) if can_edit_content?
        @post.save!
        @post.author_for(current_user)&.update!(private_note: @post.private_note) if is_author
      end
    rescue ActiveRecord::RecordInvalid => e
      render_errors(@post, action: 'updated', now: true, err: e)

      @audits = { post: @post.audits.count }
      @reply_bookmarks = {}
      editor_setup
      render :edit
    else
      flash[:success] = "Post updated."
      redirect_to @post
    end
  end

  def destroy
    unless @post.deletable_by?(current_user)
      flash[:error] = "You do not have permission to modify this post."
      redirect_to @post and return
    end

    begin
      @post.destroy!
    rescue ActiveRecord::RecordNotDestroyed => e
      render_errors(@post, action: 'deleted', err: e)
      redirect_to @post
    else
      flash[:success] = "Post deleted."
      redirect_to continuities_path
    end
  end

  def search
    @page_title = 'Search Posts'
    use_javascript('search')

    # don't start blank if the parameters are set
    @setting = Setting.where(id: params[:setting_id]) if params[:setting_id].present?
    @character = Character.where(id: params[:character_id]) if params[:character_id].present?
    @user = User.active.full.where(id: params[:author_id]).ordered if params[:author_id].present?

    no_tests = true
    if params[:board_id].present?
      @board = Board.where(id: params[:board_id])
      no_tests = false # skip default board_id filter if we have a board_id (allows searching Site testing)
    end
    @exclude_boards = Board.where(id: params[:exclude_board_ids]) if params[:exclude_board_ids].present?

    return unless params[:commit].present?

    response.headers['X-Robots-Tag'] = 'noindex'
    record_search_shape(used_search_filters(SEARCH_FILTERS))
    @search_results = Post.ordered
    @search_results = @search_results.where(board_id: params[:board_id]) if params[:board_id].present?
    @search_results = @search_results.where.not(board_id: params[:exclude_board_ids]) if params[:exclude_board_ids].present?
    @search_results = @search_results.where(id: Setting.find(params[:setting_id]).post_tags.pluck(:post_id)) if params[:setting_id].present?
    subject = params[:subject].to_s.strip
    if subject.present?
      if params[:abbrev].present?
        search = subject.chars.join('% ')
        @search_results = @search_results.where('subject ILIKE ?', "%#{search}%")
      elsif params[:exact].present?
        @search_results = @search_results.where('subject ILIKE ?', "%#{subject}%")
      else
        pruned = detect_pruned_words(subject)
        if pruned[:all_pruned]
          @search_results = @search_results.where('subject ILIKE ?', "%#{subject}%")
          @pruned_words = pruned[:pruned_words]
          @all_pruned = true
        else
          @search_results = @search_results.search(subject).where('subject ILIKE ?', "%#{subject}%")
          @pruned_words = pruned[:pruned_words] if pruned[:pruned_words].any?
        end
      end
    end
    @search_results = @search_results.complete if params[:completed].present?
    if params[:author_id].present?
      # get author matches for posts that have at least one
      author_posts = Post::Author.where(user_id: params[:author_id]).group(:post_id)
      # select posts that have all of them
      author_posts = author_posts.having('COUNT(post_authors.user_id) = ?', params[:author_id].length).pluck(:post_id)
      @search_results = @search_results.where(id: author_posts)
    end
    @search_results = @search_results.with_character(params[:character_id]) if params[:character_id].present?
    @search_results = @search_results.not_ignored_by(current_user) if current_user&.hide_from_all && params[:hide_ignored].present?
    @search_results = posts_from_relation(@search_results, show_blocked: !!params[:show_blocked], no_tests: no_tests)
  end

  # The dismiss link on a post posts through rails-ujs; without JavaScript it arrives here as a GET. Show a plain form
  # that makes the same POST instead of a 404.
  def confirm_warnings
    response.headers['X-Robots-Tag'] = 'noindex'
    @page_title = 'Dismiss content warnings'
  end

  def warnings
    if logged_in?
      @post.hide_warnings_for(current_user)
      flash[:success] = "Content warnings have been hidden for this thread. Proceed at your own risk. "
      flash[:success] += "Please be aware that this will reset if new warnings are added later."
    else
      session[:ignore_warnings] = true
      flash[:success] = "All content warnings have been hidden. Proceed at your own risk."
    end
    params = {}
    params[:page] = page unless page.to_s == '1'
    params[:per_page] = per_page unless per_page.to_s == (current_user.try(:per_page) || 25).to_s
    redirect_to post_path(@post, params)
  end

  def split
    @page_title = 'Split Post'
  end

  def do_split
    unless (@reply = Reply.find_by(id: params[:reply_id]))
      flash[:error] = "Reply could not be found."
      redirect_to post_path(@post) and return
    end

    unless @reply.post == @post
      flash[:error] = "Reply given by id is not present in this post."
      redirect_to post_path(@post) and return
    end

    if params[:subject].blank?
      flash[:error] = "Subject must not be blank."
      redirect_to split_post_path(@post, reply_id: params[:reply_id]) and return
    end
    preview_split and return if params[:button_preview].present?

    SplitPostJob.perform_later(params[:reply_id], params[:subject])
    flash[:success] = "Post will be split."
    redirect_to post_path(@post)
  end

  private

  def preview
    @post ||= Post.new(user: current_user)
    @post.assign_attributes(permitted_params(false))
    @post.board ||= Board.find_by(id: 3)

    process_npc(@post, permitted_character_params)

    @author_ids = params.fetch(:post, {}).fetch(:unjoined_author_ids, [])
    @viewer_ids = params.fetch(:post, {}).fetch(:viewer_ids, [])
    @settings = process_tags(Setting, obj_param: :post, id_param: :setting_ids)
    @content_warnings = process_tags(ContentWarning, obj_param: :post, id_param: :content_warning_ids)
    @labels = process_tags(Label, obj_param: :post, id_param: :label_ids)

    @written = @post

    @audits = { post: @post.audits.count } if @post.id.present?
    @reply_bookmarks = {}

    editor_setup
    @page_title = 'Previewing: ' + @post.subject.to_s
    render :preview
  end

  def preview_split
    @page_title = 'Preview Split Post'
    render :preview_split
  end

  def mark_unread
    if params[:at_id].present?
      reply = Reply.find(params[:at_id])
      if reply && reply.post == @post
        @post.mark_read(current_user, at_time: reply.created_at - 1.second, force: true)
        flash[:success] = "Post has been marked as read until reply ##{reply.id}."
      end
      return redirect_to unread_posts_path
    end

    # Marking the whole post unread starts it over, so content warnings dismissed for it show again too.
    view = @post.views.find_by(user_id: current_user.id)
    warnings_restored = view&.warnings_hidden?
    view&.update!(read_at: nil, warnings_hidden: false)
    flash[:success] = "Post has been marked as unread"
    flash[:success] += ", and its content warnings will show again" if warnings_restored
    redirect_to unread_posts_path
  end

  def mark_hidden
    if params[:hidden].to_s == 'true'
      @post.ignore(current_user)
      flash[:success] = "Post has been hidden"
    else
      @post.unignore(current_user)
      flash[:success] = "Post has been unhidden"
    end
    redirect_to @post
  end

  def change_status
    unless Post.statuses.key?(params[:status])
      flash[:error] = "Invalid status selected."
      return redirect_to @post
    end

    begin
      Post.transaction do
        @post.update!(status: params[:status])
        @post.mark_read(current_user, at_time: @post.tagged_at)
      end
    rescue ActiveRecord::RecordInvalid => e
      render_errors(@post, action: 'updated', class_name: 'Status', err: e)
    else
      flash[:success] = "Post has been marked #{@post.status}."
    end
    redirect_to @post
  end

  def change_authors_locked
    @post.authors_locked = (params[:authors_locked] == 'true')
    begin
      @post.save!
    rescue ActiveRecord::RecordInvalid => e
      render_errors(@post, action: 'updated', err: e)
    else
      flash[:success] = "Post has been #{@post.authors_locked? ? 'locked to' : 'unlocked from'} current authors."
    end
    redirect_to @post
  end

  def editor_setup
    super
    @permitted_authors = User.active.full.ordered - (@post.try(:joined_authors) || [])
    @author_ids = permitted_params[:unjoined_author_ids].compact_blank.map(&:to_i) if permitted_params.key?(:unjoined_author_ids)
    @author_ids ||= @post.try(:unjoined_author_ids) || []
  end

  def import_thread
    begin
      importer = PostImporter.new(params[:dreamwidth_url])
      importer.import(import_params, user: current_user)
    rescue PostImportError => e
      flash.now[:error] = e.api_error
      params[:view] = 'import'
      editor_setup
      render :new
    else
      flash[:success] = "Post has begun importing. You will be updated on progress via site message."
      redirect_to posts_path
    end
  end

  def check_privacy
    return true unless @post.valid? # fall through to regular failures with validation problems
    return true if @post.board.mega? # we care less about confirming if it's a megacont
    priv = Concealable::PRIVACY_ORDERING.find_index(@post.privacy)
    authors = User.where(id: @post.unjoined_author_ids + [@post.user_id])
    lowest = authors.filter_map { |author| Concealable::PRIVACY_ORDERING.find_index(author.default_privacy) }.min
    return true if priv.nil? || lowest.nil?
    priv <= lowest
  end

  def find_model
    # show renders the post itself through replies/_single, so fetch its display fields in the same query
    @post = (action_name == 'show' ? Post.with_display_attributes : Post).find_by(id: params[:id])

    unless @post
      flash[:error] = "Post could not be found."
      redirect_to continuities_path and return
    end

    unless @post.visible_to?(current_user)
      flash[:error] = "You do not have permission to view this post."
      redirect_to continuities_path and return
    end

    @page_title = @post.subject
  end

  def require_edit_permission
    return if @post.editable_by?(current_user) || @post.metadata_editable_by?(current_user)
    flash[:error] = "You do not have permission to modify this post."
    redirect_to @post
  end

  def require_create_permission
    return unless current_user.read_only?
    flash[:error] = "You do not have permission to create posts."
    redirect_to posts_path and return
  end

  def require_import_permission
    return unless params[:view] == 'import' || params[:button_import].present?
    return if current_user.has_permission?(:import_posts)
    flash[:error] = "You do not have access to this feature."
    redirect_to new_post_path
  end

  def require_locked_authorship
    return if @post.authors_locked
    flash[:error] = "Post must be locked to current authors to be split."
    redirect_to @post
  end

  # Inviting coauthors who haven't replied yet is capped: otherwise one post could invite everyone, e.g. to find
  # out who has blocked you. Unjoined invites are assigned as soon as they're set on a saved post, so this is checked
  # before assigning. A post already over the cap (from before it existed) can keep its list but not grow it.
  def unjoined_author_limit_error
    ids = permitted_params[:unjoined_author_ids]
    return if ids.nil?
    ids = ids.compact_blank.map(&:to_i).uniq - [current_user.id, @post&.user_id]
    allowed = [Post::MAX_UNJOINED_AUTHORS, @post&.persisted? ? @post.unjoined_post_authors.count : 0].max
    return if ids.size <= allowed
    "You can invite at most #{Post::MAX_UNJOINED_AUTHORS} coauthors who haven't replied yet."
  end

  def update_params
    permitted = permitted_params
    return permitted if can_edit_content?
    permitted.except(*CONTENT_PARAMS)
  end

  # other authors may only change the post's metadata
  def can_edit_content?
    @post.editable_by?(current_user) || current_user.has_permission?(:edit_posts)
  end

  def permitted_params(include_associations=true)
    allowed_params = [
      :board_id,
      :section_id,
      :privacy,
      :subject,
      :description,
      :content,
      :character_id,
      :icon_id,
      :character_alias_id,
      :authors_locked,
      :audit_comment,
      :private_note,
      :editor_mode,
    ]

    # prevents us from setting (and saving) associations on preview()
    if include_associations
      allowed_params << {
        unjoined_author_ids: [],
        viewer_ids: [],
      }
    end

    params.fetch(:post, {}).permit(allowed_params)
  end

  def import_params
    allowed_params = [
      :board_id,
      :section_id,
      :status,
      :threaded,
    ]
    params.permit(allowed_params)
  end
end
