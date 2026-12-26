# frozen_string_literal: true
require 'will_paginate/array'

class RepliesController < WritableController
  # Reply search parameters that change the query, recorded by name for monitoring (see record_search_shape).
  SEARCH_FILTERS = %i(subj_content author_id character_id icon_id template_id board_id exclude_board_ids post_id sort condensed).freeze

  before_action :login_required, except: [:search, :show, :history]
  before_action :get_multi_replies, only: [:create, :update]
  before_action :find_model, only: [:show, :history, :edit, :update, :destroy]
  before_action :editor_setup, only: [:edit]
  before_action :require_create_permission, only: [:create]
  before_action :require_multi_reply_edit_permission, only: [:create]
  before_action :require_post_permission, only: [:create]
  before_action :require_edit_permission, only: [:edit, :update]

  def search
    @page_title = 'Search Replies'
    use_javascript('search')

    @post = Post.find_by(id: params[:post_id]) if params[:post_id].present?
    @icon = Icon.find_by(id: params[:icon_id]) if params[:icon_id].present?

    if @post&.visible_to?(current_user)
      gon.post_id = @post.id
    elsif @post
      # post exists but not visible
      @post = nil
      params[:commit] = nil
      flash.now[:error] = "You do not have permission to view this post."
    end

    searcher = Reply::Searcher.new(current_user: current_user, post: @post)
    searcher.setup(params)

    @users = searcher.users
    @characters = searcher.characters
    @templates = searcher.templates
    @boards = searcher.boards
    @exclude_boards = searcher.exclude_boards

    return unless params[:commit].present?

    response.headers['X-Robots-Tag'] = 'noindex'
    filters = used_search_filters(SEARCH_FILTERS)
    record_search_shape(filters)

    if params[:subj_content].present?
      pruned = detect_pruned_words(params[:subj_content])
      @pruned_words = pruned[:pruned_words]
      @all_pruned = pruned[:all_pruned]
    end
    if @all_pruned
      # Postgres drops every word, and a search with no words matches nothing; say so instead of running it.
      @search_results = Reply.none.paginate(page: 1)
      @templates = searcher.templates
      @audits = []
      @reply_bookmarks = {}
      return
    end

    begin
      @search_results = searcher.search(params, page: page)
      # Run the page query and the total count here rather than lazily in the view, so a statement
      # timeout can be reported to the person searching instead of being a 500 page.
      @search_results.load
      @search_results.total_entries
    rescue ActiveRecord::QueryCanceled
      # Logged with a fixed prefix so it can be found in the logs (it no longer raises an error report).
      # Only the shape of the search is recorded, not what was searched for.
      Rails.logger.warn(
        "[reply_search_timeout] page=#{page} user_id=#{current_user&.id.inspect} post_id=#{@post&.id.inspect} " \
        "filters=#{filters} " \
        "term_length=#{params[:subj_content].to_s.length}",
      )
      flash.now[:error] = "That search took too long. Try narrowing it, for example to one continuity, author or character."
      @search_results = Reply.none.paginate(page: 1)
    end
    if searcher.sorted_by_date && flash.now[:error].blank?
      flash.now[:notice] = "This search matches a very large number of replies, so results are sorted newest first instead of by relevance. " \
                           "Add more words or filters to rank by relevance."
    end
    @templates = searcher.templates
    @audits = []
    @reply_bookmarks = {}
  end

  def create
    if params[:button_preview]
      draft = make_draft
      preview_reply(ReplyDraft.reply_from_draft(draft)) and return
    elsif params[:button_submit_previewed_multi_reply]
      if editing_multi_reply?
        edit_reply(true)
      else
        post_replies
      end
      return
    elsif params[:button_discard_multi_reply]
      flash[:success] = "Replies discarded."
      if editing_multi_reply?
        # Editing multi reply, going to redirect back to the reply I'm editing
        redirect_to reply_path(@reply, anchor: "reply-#{@reply.id}")
      else
        # Posting a new multi reply, go back to unread
        redirect_to post_path(params[:reply][:post_id], page: :unread, anchor: :unread)
      end
      return
    end

    reply = Reply.new(permitted_params)
    reply.user = current_user
    process_npc(reply, permitted_character_params)

    if params[:button_add_more]
      # If they click "Add More", fetch the existing array of multi replies if present and add the current permitted_params to that list
      add_to_multi_reply(reply, permitted_params)
    elsif editing_multi_reply?
      edit_reply(true, new_multi_reply: reply)
    else
      post_replies(new_reply: reply)
    end
  end

  def show
    @page_title = @post.subject
    params[:page] ||= @reply.post_page(per_page)

    check_permalink_read_position if logged_in?

    show_post(params[:page])
  end

  def history
  end

  def edit
  end

  def update
    @reply.assign_attributes(permitted_params.except(:post_id))
    process_npc(@reply, permitted_character_params)
    if params[:button_preview]
      preview_reply(@reply) and return
    elsif params[:button_add_more]
      # This will take us to reply create instead, but this reply's ID will be saved
      add_to_multi_reply(@reply, permitted_params) and return
    end

    if current_user.id != @reply.user_id && @reply.audit_comment.blank?
      flash[:error] = "You must provide a reason for your moderator edit."
      editor_setup
      render :edit and return
    end

    @reply.skip_post_update = true if params[:minor].present?

    edit_reply(false)
  end

  def destroy
    unless @reply.deletable_by?(current_user)
      flash[:error] = "You do not have permission to modify this reply."
      redirect_to post_path(@reply.post) and return
    end

    previous_reply = @reply.send(:previous_reply)
    to_page = previous_reply.try(:post_page, per_page) || 1

    # to destroy subsequent replies, do @reply.destroy_subsequent_replies
    begin
      @reply.destroy!
    rescue ActiveRecord::RecordNotDestroyed => e
      render_errors(@reply, action: 'deleted', err: e)
      redirect_to reply_path(@reply, anchor: "reply-#{@reply.id}")
    else
      flash[:success] = "Reply deleted."
      redirect_to post_path(@reply.post, page: to_page)
    end
  end

  def restore
    audit = Audited::Audit.where(action: 'destroy').order(id: :desc).find_by(auditable_type: 'Reply', auditable_id: params[:id])
    unless audit
      flash[:error] = "Reply could not be found."
      redirect_to continuities_path and return
    end

    if audit.auditable
      flash[:error] = "Reply does not need restoring."
      redirect_to post_path(audit.associated) and return
    end

    new_reply = Reply.new(audit.audited_changes)
    new_reply.created_at = Audited::Audit.order(id: :asc).find_by(action: 'create', auditable_type: 'Reply', auditable_id: params[:id]).created_at
    unless new_reply.editable_by?(current_user)
      flash[:error] = "You do not have permission to modify this reply."
      redirect_to post_path(new_reply.post) and return
    end

    new_reply.is_import = true
    new_reply.skip_notify = true
    new_reply.id = audit.auditable_id

    following_replies = new_reply.post.replies.where('id > ?', new_reply.id).order(id: :asc)
    new_reply.skip_post_update = following_replies.exists?
    new_reply.reply_order = following_replies.first&.reply_order

    Reply.transaction do
      following_replies.update_all('reply_order = reply_order + 1') # rubocop:disable Rails/SkipsModelValidations
      new_reply.save!
    end

    flash[:success] = "Reply restored."
    redirect_to reply_path(new_reply)
  end

  private

  def find_model
    @reply = Reply.find_by(id: params[:id])

    unless @reply
      flash[:error] = "Post could not be found."
      redirect_to continuities_path and return
    end

    if action_name == 'show'
      # show renders the post itself through replies/_single, so fetch its display fields in the same query
      @post = Post.with_display_attributes.find(@reply.post_id)
      @reply.association(:post).target = @post
    else
      @post = @reply.post
    end
    unless @post.visible_to?(current_user)
      flash[:error] = "You do not have permission to view this post."
      redirect_to continuities_path and return
    end

    @page_title = @post.subject
  end

  # Only skips auto-advancing when the permalink jumps ahead of the unread boundary; mark_read's own regression guard already covers the reverse case.
  def check_permalink_read_position
    @permalink_reply = @reply
    cur_page = params[:page].to_s.to_i
    return if cur_page <= 0

    unread = @post.first_unread_for(current_user)
    unread_page = if unread.nil?
      @post.replies.paginate(per_page: per_page, page: 1).total_pages
    elsif unread.is_a?(Post)
      1
    else
      unread.post_page(per_page)
    end
    return if unread_page >= cur_page

    @permalink_jumped_ahead = true
  end

  def require_create_permission
    return unless current_user.read_only?
    flash[:error] = "You do not have permission to create replies."
    redirect_to continuities_path and return
  end

  def require_edit_permission
    return if @reply.editable_by?(current_user)
    flash[:error] = "You do not have permission to modify this reply."
    redirect_to post_path(@reply.post)
  end

  # Saving an edited multi reply goes through create, not update, so it needs the same checks as update
  def require_multi_reply_edit_permission
    return unless editing_multi_reply?
    return if @reply.post.visible_to?(current_user) && @reply.editable_by?(current_user)
    flash[:error] = "You do not have permission to modify this reply."
    redirect_to continuities_path
  end

  # New replies, previews and drafts are only for posts the user can see, and new replies only for posts they can tag
  def require_post_permission
    editing = editing_multi_reply?

    # when editing, everything stays in the edited reply's post, whose access was checked above
    post_ids = @multi_replies.map(&:post_id) + [permitted_params[:post_id]]
    post_ids << @reply.post_id if editing
    post_ids = post_ids.compact_blank.map(&:to_i).uniq
    if post_ids.size > 1
      flash[:error] = "Replies must all be in the same post."
      redirect_to posts_path and return
    end

    # a missing post is reported by the reply's own validation
    return unless (reply_post = Post.find_by(id: post_ids.first))

    unless reply_post.visible_to?(current_user)
      flash[:error] = "You do not have permission to view this post."
      redirect_to continuities_path and return
    end

    # editing a reply needs no tagging rights, as with update
    return if editing || params[:button_preview] || params[:button_add_more] || params[:button_discard_multi_reply]
    return if reply_post.taggable_by?(current_user)
    flash[:error] = "You do not have permission to reply to this post."
    redirect_to post_path(reply_post)
  end

  def get_multi_replies
    # Get the multi replies stored in the page JSON
    # Only the first reply can have an ID, the one being edited; the rest are new
    @multi_replies_params = JSON.parse(params.fetch(:multi_replies_json, "[]")).map.with_index do |reply_json, idx|
      permitted_params(ActionController::Parameters.new({ reply: reply_json }), idx.zero? ? [:id] : [])
    end
    @multi_replies = @multi_replies_params.map do |reply_params|
      Reply.new(reply_params).tap { |r| r.user = current_user }
    end
  end

  def preview_reply(reply)
    # Previewing a specific reply
    @post = reply.post
    @reply = reply
    @reply.user = current_user unless @reply.user
    @audits = @reply.id.present? ? { @reply.id => @reply.audits.count } : {}
    @reply_bookmarks = {}
    @adding_to_multi_reply = false
    preview_replies
  end

  def add_to_multi_reply(reply, reply_params)
    # Adding a new reply to a multi reply
    post_id = params[:reply][:post_id]
    ReplyDraft.draft_for(post_id, current_user.id)&.destroy!

    # Save NPC
    if reply.character&.new_record?
      if reply.character.save
        flash[:success] = "Your new NPC has been persisted!"
        params[:reply][:character_id] = reply.character.id
        reply_params[:character_id] = reply.character.id
        reply.character_id = reply.character.id
      else
        flash[:error] = "There was a problem persisting your new NPC."
      end
    end

    # Add reply to list of multi replies
    reply.user = current_user unless reply.user
    @multi_replies << reply
    reply_params[:id] = reply.id if reply.id.present?
    @multi_replies_params << reply_params

    # Set up editor
    @post = reply.post
    empty_reply_hash = permitted_params.permit(:character_id, :character_alias_id)
    @reply = @post.build_new_reply_for(current_user, empty_reply_hash)
    @reply.assign_default_icon(current_user)
    @reply.editor_mode = reply.editor_mode
    @adding_to_multi_reply = true
    @audits = {}
    @reply_bookmarks = {}

    preview_replies
  end

  # The previewed multi replies again, under the unseen ones, with an empty editor to add more
  def show_previewed_replies_again(last_reply)
    @post = last_reply.post
    @reply = @post.build_new_reply_for(current_user, {})
    @reply.assign_default_icon(current_user)
    @reply.editor_mode = last_reply.editor_mode
    @adding_to_multi_reply = true
    @audits ||= {}
    @reply_bookmarks = {}
    preview_replies
  end

  def preview_replies
    @page_title = @post.subject

    editor_setup
    render :preview
  end

  def post_replies(new_reply: nil)
    if new_reply.present?
      @multi_replies << new_reply
      @multi_replies_params << permitted_params
    end

    first_reply = @multi_replies.first
    replies_post = first_reply.post
    if replies_post.present?
      # Logic to check for reply duplication and unseen replies
      last_seen_reply_order = replies_post.last_seen_reply_for(current_user).try(:reply_order)
      @unseen_replies = replies_post.replies.ordered.paginate(page: 1, per_page: 10)
      if last_seen_reply_order.present?
        @unseen_replies = @unseen_replies.where('reply_order > ?', last_seen_reply_order)
        @audits = Audited::Audit.where(auditable_type: 'Reply', auditable_id: @unseen_replies.map(&:id)).group(:auditable_id).count
      end
      most_recent_unseen_reply = @unseen_replies.last

      if params[:allow_dupe].blank?
        # Confirm that the user really wants the first of their new replies to match the latest reply on the thread
        last_by_user = replies_post.replies.where(user_id: first_reply.user_id).ordered.last
        match_attrs = ['content', 'icon_id', 'character_id', 'character_alias_id']
        if last_by_user.present? && last_by_user.attributes.slice(*match_attrs) == first_reply.attributes.slice(*match_attrs)
          flash.now[:error] = "This looks like a duplicate. Did you attempt to post this twice? Please resubmit if this was intentional."
          @allow_dupe = true
          if most_recent_unseen_reply.nil? || (most_recent_unseen_reply.id == last_by_user.id && @unseen_replies.one?)
            preview_reply(first_reply)
          elsif new_reply.nil?
            show_previewed_replies_again(first_reply)
          else
            draft = make_draft(false)
            preview_reply(ReplyDraft.reply_from_draft(draft))
          end
          return
        end
      end

      if most_recent_unseen_reply.present?
        # Show a list of unseen replies before posting a new one
        replies_post.mark_read(current_user, at_time: replies_post.read_time_for(@unseen_replies))
        num = @unseen_replies.count
        pluraled = num > 1 ? "have been #{num} new replies" : "has been 1 new reply"
        flash.now[:error] = "There #{pluraled} since you last viewed this post."

        # special handling to keep the latest reply out of the preview list
        @multi_replies.delete(new_reply)
        @multi_replies_params.delete(permitted_params)

        # Posting replies already previewed sends no editor to keep as a draft (#2532): show them again to post
        show_previewed_replies_again(first_reply) and return if new_reply.nil?

        draft = make_draft
        preview_reply(ReplyDraft.reply_from_draft(draft)) and return
      end
    end

    begin
      Reply.transaction { @multi_replies.each(&:save!) }
    rescue ActiveRecord::RecordInvalid => e
      errored_reply = @multi_replies.detect { |r| r.errors.present? } || first_reply
      render_errors(errored_reply, action: 'created', now: true, err: e)

      redirect_to posts_path and return unless errored_reply.post
      redirect_to post_path(errored_reply.post) and return
    end

    flash[:success] = "#{'Reply'.pluralize(@multi_replies.length)} posted."
    redirect_to reply_path(first_reply, anchor: "reply-#{first_reply.id}")
  end

  def editing_multi_reply?
    # If the list of params is present and the first item on the list has the ID stored, I am editing it
    # @reply isn't set correctly at this point so I update it to be the reply found by the first multi-reply element's ID
    @multi_replies_params.present? && (@reply = Reply.find_by(id: @multi_replies_params.first["id"]))
  end

  def edit_reply(editing_multi_reply, new_multi_reply: nil)
    begin
      Reply.transaction do
        edit_multi_replies(new_multi_reply) if editing_multi_reply

        @reply.save!
        move_last_reply if editing_multi_reply
      end
    rescue ActiveRecord::RecordInvalid => e
      if @multi_replies.blank?
        render_errors(@reply, action: 'updated', now: true, err: e)
      else
        errored_reply = @multi_replies.detect { |r| r.errors.present? } || @reply
        render_errors(errored_reply, action: 'updated', now: true, err: e)
      end

      @post ||= @reply.post
      @audits = { @reply.id => @post.audits.count }
      @reply_bookmarks = {}
      editor_setup
      render :edit
    else
      flash[:success] = "Reply updated."
      redirect_to reply_path(@reply, anchor: "reply-#{@reply.id}")
    end
  end

  def edit_multi_replies(new_multi_reply)
    # Add new replies after the one being edited and before the next
    if new_multi_reply.present?
      # Including the reply in the text editor, not just the ones in the JSON
      @multi_replies << new_multi_reply
      @multi_replies_params << permitted_params
    end
    reply_contents = @reply.dup

    # Modify the original reply with the parameters of the first reply in the JSON
    @reply.assign_attributes(@multi_replies_params.shift)
    @multi_replies.shift

    # Check whether there are any further replies beyond the very first one
    num_new_replies = @multi_replies_params.length
    return if num_new_replies == 0

    # Reorder the replies after this one
    original_order = @reply.order
    following_replies = @reply.post.replies.where("reply_order > ?", original_order)
    following_replies.update_all(["reply_order = reply_order + ?", num_new_replies]) # rubocop:disable Rails/SkipsModelValidations

    # Create the new replies
    @multi_replies_params.each_with_index do |reply_params, idx|
      # Create a fake temporary reply with the contents of the original one to be in history
      @multi_replies[idx] = new_reply = reply_contents.dup
      new_reply.order = original_order + idx + 1
      new_reply.created_at = @reply.created_at
      new_reply.skip_post_update = true
      new_reply.is_import = true
      new_reply.skip_notify = true
      new_reply.save!

      # Update the new reply added with the actual params that should be there
      new_reply.update!(reply_params)
    end
  end

  # The new replies skip updating the post, so if they were added after its last reply it still points at the old one
  def move_last_reply
    return if @multi_replies.blank?
    post = Post.find_by(id: @reply.post_id, last_reply_id: @reply.id)
    post&.update_columns(last_reply_id: @multi_replies.last.id) # rubocop:disable Rails/SkipsModelValidations
  end
end
