# frozen_string_literal: true
class PostPresenter
  attr_reader :post

  def initialize(post)
    @post = post
  end

  def as_json(options={})
    return min_json(post) if options[:min]
    post_json = options[:include] ? included_json(post, options[:include]) : includeless_json(post)
    post_json[:num_unread_replies] = options[:unread_counts].fetch(post.id, 0) if options[:unread_counts]
    post_json
  end

  private

  def min_json(post)
    post.as_json_without_presenter(only: [:id, :subject])
  end

  def includeless_json(post)
    attrs = %w(id subject description created_at tagged_at status section_order)
    post_json = post.as_json_without_presenter(only: attrs)
    post_json.merge({
      board: post.board,
      section: post.section,
      authors: post.ordered_joined_authors,
      num_replies: post.reply_count,
    })
  end

  def included_json(post, includes)
    post_json = includeless_json(post)
    if includes.include?(:content)
      post_json[:content] = post.content
      post_json[:editor_mode] = post.editor_mode
      post_json[:content_html] = ApplicationController.helpers.written_content(post)
    end
    post_json[:character] = character(post) if includes.include?(:character)
    post_json[:icon] = icon(post) if includes.include?(:icon)
    post_json
  end

  def character(post)
    return unless post.character_id
    {
      id: post.character_id,
      name: post.name,
      screenname: post.screenname,
    }
  end

  def icon(post)
    return unless post.icon_id
    {
      id: post.icon_id,
      url: post.url,
      keyword: post.keyword,
    }
  end
end
