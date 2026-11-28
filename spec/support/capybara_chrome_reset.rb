# frozen_string_literal: true

require 'capybara/selenium/driver'

# Capybara 3.40.0 (the latest release) ends ChromeDriver#reset! with the CDP command Storage.clearDataForOrigin for the
# origin "*", which Chrome 158 rejects ("invalid argument: * is not a valid URL"), so every JS system spec errors in its
# teardown (teamcapybara/capybara#2865). Clear the cookies of every origin with Network.clearBrowserCookies instead, and
# the other storage types for the app server's origin, the only one the specs visit.
# Applies only up to 3.40.0, so a Capybara release with the fix turns it off; then delete this file.
module ChromeResetWithoutWildcardOrigin
  private

  def execute_cdp(cmd, params={})
    return super unless cmd == 'Storage.clearDataForOrigin' && params[:origin] == '*'

    super('Network.clearBrowserCookies')
    other_types = params[:storageTypes].to_s.split(',') - ['cookies']
    origin = Capybara.current_session.server&.base_url
    return if other_types.empty? || origin.nil?

    super('Storage.clearDataForOrigin', { origin: origin, storageTypes: other_types.join(',') })
  end
end

if Gem.loaded_specs['capybara'].version <= Gem::Version.new('3.40.0')
  Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeResetWithoutWildcardOrigin)
end
