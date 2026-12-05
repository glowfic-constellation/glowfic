# frozen_string_literal: true
class PostImporter < Object
  def initialize(url)
    @url = url
  end

  def import(params, user:)
    validate_url!
    validate_duplicate!(params[:board_id], import_anyway: params[:import_anyway].present?) unless params[:threaded]
    validate_usernames!

    ScrapePostJob.perform_later(@url, params.except(:import_anyway), user: user)
  end

  def self.valid_dreamwidth_url?(url)
    # this is simply checking for a properly formatted Dreamwidth URL
    # errors when actually querying the URL are handled by ScrapePostJob
    return false if url.blank? || url.exclude?('dreamwidth')
    parsed_url = URI.parse(url)
    return false unless ['http', 'https'].include?(parsed_url.scheme)
    host = parsed_url.host
    return false if host.blank?
    host == 'dreamwidth.org' || host.end_with?('.dreamwidth.org')
  rescue URI::InvalidURIError
    false
  end

  private

  def validate_url!
    raise InvalidDreamwidthURL.new('Invalid URL provided.') unless self.class.valid_dreamwidth_url?(@url)
  end

  # The same title in the same continuity is taken to be this thread, imported before. The same title elsewhere
  # often is too (#617: one thread was imported into two continuities), but titles do repeat, so the importer can
  # tick "Import anyway" for those.
  def validate_duplicate!(board_id, import_anyway: false)
    subject = dreamwidth_doc.at_css('.entry .entry-title').text.strip
    same_title = Post.where(subject: subject)
    if (subj_post = same_title.find_by(board_id: board_id))
      raise AlreadyImported.new("This thread has already been imported! " + ScrapePostJob.view_post(subj_post.id))
    end
    return if import_anyway
    return unless (subj_post = same_title.ordered_by_id.first)
    msg = "A thread with this title has already been imported into another continuity. " + ScrapePostJob.view_post(subj_post.id) +
          " If this is a different thread, tick \"Import anyway\" and import it again."
    raise AlreadyImported.new(msg)
  end

  def validate_usernames!
    missing_usernames = calculate_missing_usernames
    return unless missing_usernames.present?

    msg = "The following usernames were not recognized. " \
          "Please have the correct author create a character with the correct screenname, " \
          "or contact Marri if you wish to map a particular screenname to " \
          "'your base account posting without a character'."
    raise MissingUsernames.new(msg, missing_usernames)
  end

  def calculate_missing_usernames
    usernames = dreamwidth_doc.css('.poster span.ljuser b').map(&:text).uniq
    usernames -= ReplyScraper::BASE_ACCOUNTS.keys
    poster_names = dreamwidth_doc.css('.entry-poster span.ljuser b')
    usernames -= [poster_names.last.text] if poster_names.many?
    usernames -= Character.where(screenname: usernames).pluck(:screenname)
    dashed = usernames.map { |u| u.tr("_", "-") }
    usernames - Character.where(screenname: dashed).pluck(:screenname).map { |u| u.tr('-', '_') }
  end

  def dreamwidth_doc
    return @dreamwidth_doc if @dreamwidth_doc.present?
    data = DreamwidthFetcher.get(@url)
    Rails.logger.debug { "Downloaded #{@url} for scraping" }
    @dreamwidth_doc = Nokogiri::HTML(data)
  end
end

class PostImportError < ApiError; end
class MissingUsernames < PostImportError; end
class AlreadyImported < PostImportError; end
class InvalidDreamwidthURL < PostImportError; end
