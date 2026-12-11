# frozen_string_literal: true
require 'resolv'

# Switches icons hosted elsewhere from http:// to https:// where the https address serves an image. Browsers block or
# warn about http images on an https page, so these icons show as broken or "not secure".
#
# Used by `rake icons:https` (a dry run that only reports) and `rake icons:https APPLY=1` (saves). Safe to re-run: it
# only looks at icons still on http://. A host whose https doesn't answer at all (no TLS, refused, timeout) is
# skipped for the rest of the run after its first failure, so a dead host costs one timeout, not one per icon.
class Icon::HttpsUpgrade
  TIMEOUT = 5 # seconds, to connect and to read the response headers
  MAX_REDIRECTS = 3
  HOST_ERRORS = [
    OpenSSL::SSL::SSLError, SocketError, Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH,
    Errno::ENETUNREACH, Net::OpenTimeout, Net::ReadTimeout,
  ].freeze

  Result = Struct.new(:icon_id, :host, :outcome, :detail)

  def initialize(apply: false, out: $stdout)
    @apply = apply
    @out = out
    @dead_hosts = {}
  end

  def run(scope=Icon.where("url LIKE 'http://%'"))
    results = scope.find_each.map do |icon|
      upgrade(icon).tap { |result| @out.puts(result.to_a.join("\t")) }
    end
    summarize(results)
    results
  end

  def upgrade(icon)
    uri = URI(icon.url.sub(/\Ahttp:/, 'https:'))
    host = uri.host.to_s.downcase
    return Result.new(icon.id, host, :skipped, "host failed earlier: #{@dead_hosts[host]}") if @dead_hosts.key?(host)

    problem = check(uri)
    return Result.new(icon.id, host, :failed, problem) if problem
    return Result.new(icon.id, host, :would_switch, nil) unless @apply
    return Result.new(icon.id, host, :failed, icon.errors.full_messages.to_sentence) unless icon.update(url: uri.to_s)
    Result.new(icon.id, host, :switched, nil)
  rescue *HOST_ERRORS => e
    @dead_hosts[host] = e.class.name
    Result.new(icon.id, host, :failed, e.class.name)
  rescue URI::InvalidURIError, ArgumentError => e
    Result.new(icon.id, host, :failed, e.class.name)
  end

  private

  # nil when the address serves an image over https, otherwise why not
  def check(uri, redirects=0)
    return 'redirects to http' unless uri.is_a?(URI::HTTPS)
    return 'private address' if private_host?(uri.host)

    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: TIMEOUT, read_timeout: TIMEOUT) do |http|
      # with a block the body is never downloaded, only the status and headers
      http.request(Net::HTTP::Get.new(uri)) do |response|
        case response
          when Net::HTTPSuccess
            return response.content_type.to_s.start_with?('image/') ? nil : "not an image (#{response.content_type})"
          when Net::HTTPRedirection
            return "too many redirects" if redirects >= MAX_REDIRECTS
            return check(URI.join(uri, response['location'].to_s), redirects + 1)
          else
            return "HTTP #{response.code}"
        end
      end
    end
  end

  # Icon URLs are user-supplied, so don't let one point the server at itself or its private network
  def private_host?(host)
    addresses = Resolv.getaddresses(host.to_s)
    return true if addresses.empty?
    addresses.any? do |address|
      ip = IPAddr.new(address)
      ip.private? || ip.loopback? || ip.link_local? || ip.to_s == '0.0.0.0'
    end
  end

  def summarize(results)
    @out.puts
    @out.puts(results.group_by(&:outcome).transform_values(&:size).map { |outcome, count| "#{outcome}: #{count}" }.join(', '))
    failures = results.select { |result| result.outcome == :failed }.group_by(&:host)
    failures.sort_by { |_, list| -list.size }.first(20).each do |host, list|
      @out.puts("  #{host}: #{list.size} failed (#{list.map(&:detail).tally.map { |detail, n| "#{detail} x#{n}" }.join(', ')})")
    end
  end
end
