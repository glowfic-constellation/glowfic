# frozen_string_literal: true

# Fetches a Dreamwidth page for the importer. Every URL it requests is checked to be on Dreamwidth: the one the user
# gave, the page links read from fetched pages, and each redirect (followed here by hand, a few at most). Otherwise an
# import URL or a page it links to could make the server request any address it can reach, internal ones included.
class DreamwidthFetcher
  MAX_REDIRECTS = 3
  TIMEOUT_SECONDS = 20

  def self.get(url)
    MAX_REDIRECTS.downto(0) do |redirects_left|
      raise InvalidDreamwidthURL.new('Invalid URL provided.') unless PostImporter.valid_dreamwidth_url?(url)

      response = HTTParty.get(url, follow_redirects: false, timeout: TIMEOUT_SECONDS)
      return response.body unless response.code.between?(300, 399) && response.headers['location'].present?
      break if redirects_left.zero?

      url = URI.join(url, response.headers['location']).to_s
    end
    raise InvalidDreamwidthURL.new('Too many redirects.')
  end
end
