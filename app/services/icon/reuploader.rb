# frozen_string_literal: true
class Icon::Reuploader < Object
  class UnsafeUrlError < StandardError; end

  ALLOWED_SCHEMES = %w(http https).freeze
  HTTP_OPTIONS = { follow_redirects: false, timeout: 10 }.freeze

  # The URL is user-supplied and fetched from our worker, so refuse anything that isn't plain http(s) to a public
  # address: loopback, private, link-local (incl. the cloud metadata address 169.254.169.254) and unspecified ones,
  # also when written as IPv4-mapped IPv6. Redirects aren't followed (HTTP_OPTIONS), so a public URL can't bounce the
  # request to an internal one. A DNS answer that changes between this check and the request is not covered.
  def self.check_url!(url)
    uri = URI.parse(url.to_s)
    raise UnsafeUrlError, "unsupported URL: #{url}" unless ALLOWED_SCHEMES.include?(uri.scheme&.downcase) && uri.host.present?
    addresses = Resolv.getaddresses(uri.host)
    raise UnsafeUrlError, "could not resolve #{uri.host}" if addresses.empty?
    addresses.each do |address|
      ip = IPAddr.new(address)
      ip = ip.native if ip.ipv4_mapped?
      raise UnsafeUrlError, "#{uri.host} resolves to a non-public address" if ip.loopback? || ip.private? || ip.link_local? || ip.to_i.zero?
    end
    uri
  rescue URI::InvalidURIError, IPAddr::InvalidAddressError
    raise UnsafeUrlError, "invalid URL: #{url}"
  end

  def initialize(icon)
    @icon = icon
    filename = File.basename(URI.parse(@icon.url).path)
    filename = @icon.id.to_s if filename.blank?
    @key = "users/#{icon.user_id}/icons/#{filename}"
    @content_type = validate(filename)
  end

  def process
    stream = scrape
    # can I parse this as an image and check dimensions here?
    object = S3_BUCKET.put_object(key: @key, body: stream, acl: 'public-read', content_type: @content_type, cache_control: 'public, max-age=31536000')
    update_icon(object)
  end

  private

  def validate
    self.class.check_url!(@icon.url)
    headers = HTTParty.head(@icon.url, **HTTP_OPTIONS).headers
    raise InvalidFileTypeError unless headers.content_type.starts_with?('image/')
    raise TooLargeFileError unless headers.content_length <= 300_000 # 300kb
  end

  def scrape
    sleep 0.25
    self.class.check_url!(@icon.url)
    HTTParty.get(@icon.url, **HTTP_OPTIONS).body
  rescue Net::OpenTimeout => e
    retried += 1
    base_message = "Failed to get #{url}: #{e.message}"
    if retried < max_try
      Resque.logger.debug base_message + "; retrying (tried #{retried} #{'time'.pluralize(retried)})"
      retry
    else
      Resque.logger.warn base_message
      raise
    end
  end

  def update_icon(object)
    @icon.s3_key = object.key
    url = object.public_url

    # mostly copied from Uploading Control set_s3_url
    if !Rails.env.production? && ENV.key?('MINIO_ENDPOINT') && ENV.key?('MINIO_ENDPOINT_EXTERNAL')
      # for minio and Docker compatibility, replace the guest-compatible "minio" host with the host-compatible "localhost" path
      standard_endpoint = ENV.fetch('MINIO_ENDPOINT', nil)
      replacement_endpoint = ENV.fetch('MINIO_ENDPOINT_EXTERNAL', nil)
      raise RuntimeError.new("couldn't find minio endpoint in direct post URL: #{standard_endpoint} in #{url}") unless url.include?(standard_endpoint)
      url = url.sub(standard_endpoint, replacement_endpoint)
    end

    @icon.url = url
    @icon.save!
  end
end
