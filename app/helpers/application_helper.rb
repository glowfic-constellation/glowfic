# frozen_string_literal: true
module ApplicationHelper
  TIME_FORMAT = '%b %d, %Y %l:%M %p'

  def loading_tag(**args)
    klass = 'vmid loading-icon'
    klass += ' ' + args[:class] if args[:class]
    image_tag 'icons/loading.gif', title: 'Loading...', class: klass, alt: 'Loading', id: args[:id]
  end

  def swap_icon_url
    return 'icons/swap.png' unless current_user.try(:layout)
    return 'icons/swap.png' unless current_user.layout_darkmode? || current_user.layout.start_with?('starry')
    'icons/swapgray.png'
  end

  def pretty_time(time, format: nil)
    return unless time
    content_tag(:time, datetime: time.utc.iso8601, title: time.utc.strftime("%Y-%m-%d %H:%M %Z")) do
      time.in_time_zone.strftime(format || current_user.try(:time_display) || TIME_FORMAT)
    end
  end

  def fun_name(user)
    return '(deleted user)'.html_safe if user.deleted?
    return user.username unless user.moiety
    tag.span user.username, style: "font-weight: bold; color: ##{user.moiety}"
  end

  def color_block(user)
    return unless user.moiety
    tag.span '█', style: "cursor: default; color: ##{user.moiety}", title: user.moiety_name
  end

  def unread_img
    return 'icons/note_go.png' unless current_user&.layout_darkmode?
    'icons/bullet_go.png'
  end

  def lastlink_img
    return 'icons/note_go_strong.png' unless current_user&.layout_darkmode?
    'icons/bullet_go_strong.png'
  end

  def path_for(obj, path)
    send (path + '_path') % obj.class.to_s.downcase, obj
  end

  def per_page_options(default=nil)
    default ||= per_page
    default = nil if default.to_i > 100

    options = [10, 25, 50, 100]
    options << default unless default.nil? || default.zero? || options.include?(default)
    options = Hash[*(options * 2).sort]
    options_for_select(options, default)
  end

  def timezone_options(default=nil)
    default ||= 'Eastern Time (US & Canada)'
    zones = ActiveSupport::TimeZone.all
    options_from_collection_for_select(zones, :name, :to_s, default)
  end

  def layout_options(default=nil)
    # Layout identifiers (values in this hash) are expected to not include spaces,
    # so they are suitable as HTML classes for the TinyMCE editor
    layouts = {
      Default: nil,
      Dark: 'dark',
      Iconless: 'iconless',
      Starry: 'starry',
      'Starry Dark' => 'starrydark',
      'Starry Light' => 'starrylight',
      Monochrome: 'monochrome',
      'Milky River' => 'river',
    }
    options_for_select(layouts, default)
  end

  # lang (and, for right-to-left languages, dir) for the <html> element. Built as a hash
  # so a left-to-right page gets no dir attribute at all rather than an empty one.
  def html_language_attrs
    attrs = { lang: I18n.locale }
    attrs[:dir] = 'rtl' if Glowfic::Locales.rtl?(I18n.locale)
    attrs
  end

  # The languages to show content in, best first: the reader's preferences when they have
  # set any, always ending with the language the page itself is in so there is a fallback.
  # Tag names resolve against this. `try` because mailer and bare helper contexts have no
  # current_user; they just get the page language.
  def reading_languages
    reader = try(:current_user)
    return reader.reading_languages(I18n.locale) if reader
    [I18n.locale.to_s]
  end

  # Interpolates into a translated string whose values are markup — a link, an icon, a
  # name wrapped in <span lang>. Plain `format` returns an ordinary String, so the markup
  # in it would be escaped on the way into the page; SafeBuffer#% escapes the values that
  # aren't already safe and keeps the result safe. The text itself comes from the repo's
  # own .po files, so it is trusted the same way the template around it is.
  def safe_format(text, **values)
    text.html_safe % values
  end

  # The languages the interface has been translated into. "Automatic" leaves the choice
  # to the browser's Accept-Language, which is what a user who has never touched this
  # setting gets.
  def locale_options(default=nil)
    languages = Glowfic::Locales.ui_options.to_h { |name, code| [name, code] }
    options_for_select({ _('Automatic (browser setting)') => '' }.merge(languages), default.to_s)
  end

  # Every language content can be tagged as, not just the ones the interface speaks.
  def content_language_options(default=nil)
    languages = Glowfic::Locales.content_options.to_h { |name, code| [name, code] }
    options_for_select({ _('Unset') => '' }.merge(languages), default.to_s)
  end

  # The languages a user reads, for an ordered multi-select: the saved ones first in their
  # saved order, since a <select multiple> submits values in option order, then the rest.
  def preferred_language_options(selected)
    selected = Array(selected)
    chosen, rest = Glowfic::Locales.content_options.partition { |_name, code| selected.include?(code) }
    options_for_select(chosen.sort_by { |_name, code| selected.index(code) } + rest, selected)
  end

  def time_display_options(default=nil)
    time_thing = Time.new(2016, 12, 25, 21, 34, 56).utc # Example time: "2016-12-25 21:34:56" (for unambiguous display purposes)
    time_display_list = [
      "%b %d, %Y %l:%M %p", "%b %d, %Y %H:%M", "%b %d, %Y %l:%M:%S %p", "%b %d, %Y %H:%M:%S",
      "%d %b %Y %l:%M %p", "%d %b %Y %H:%M", "%d %b %Y %l:%M:%S %p", "%d %b %Y %H:%M:%S",
      "%m-%d-%Y %l:%M %p", "%m-%d-%Y %H:%M", "%m-%d-%Y %l:%M:%S %p", "%m-%d-%Y %H:%M:%S",
      "%d-%m-%Y %l:%M %p", "%d-%m-%Y %H:%M", "%d-%m-%Y %l:%M:%S %p", "%d-%m-%Y %H:%M:%S",
      "%Y-%m-%d %l:%M %p", "%Y-%m-%d %H:%M", "%Y-%m-%d %l:%M:%S %p", "%Y-%m-%d %H:%M:%S",
    ]
    time_displays = time_display_list.index_by { |v| time_thing.strftime(v) }
    options_for_select(time_displays, default)
  end

  def sanitize_simple_link_text(text)
    Glowfic::Sanitizers.description(text)
  end

  def breakable_text(text)
    return text if text.nil?
    h(text).gsub('_', '_<wbr>').html_safe
  end

  def index_privacy_settings
    {
      'Public'              => :public,
      'Constellation Users' => :registered,
      'Private'             => :private,
    }
  end

  def message_sender(message)
    return message.sender_name if message.site_message?
    link_to(message.sender_name, message.sender)
  end

  def user_link(user, colored: false)
    username = colored ? fun_name(user) : user.username
    user_mem_link(user.id, username, user.deleted?)
  end

  def user_mem_link(user_id, username, deleted)
    return '(deleted user)'.html_safe if deleted
    link_to username, user_path(user_id)
  end
end
