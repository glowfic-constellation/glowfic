# frozen_string_literal: true

require 'selenium-webdriver'

# When the browser replaces the page while Capybara is looking at one of its elements, Chrome sometimes answers
# "Node with given id does not belong to the document". Selenium raises that as a generic UnknownError, which Capybara
# doesn't retry, so the spec fails at random. Raise it as the stale element error it is, which Capybara does retry.
module StaleNodeAsStaleElement
  STALE_NODE_MESSAGE = 'Node with given id does not belong to the document'

  private

  def execute(...)
    super
  rescue Selenium::WebDriver::Error::UnknownError => e
    raise unless e.message.include?(STALE_NODE_MESSAGE)
    raise Selenium::WebDriver::Error::StaleElementReferenceError, e.message
  end
end

Selenium::WebDriver::Remote::Bridge.prepend(StaleNodeAsStaleElement)
