# frozen_string_literal: true
source 'https://rubygems.org'

ruby '4.0.10'

gem 'api-pagination'
gem 'apipie-rails'

# when upgrading check:
# - for migrations with `rails generate audited:upgrade`
# - that the method set_audit_user has not changed, since we duplicate it in
#   ApplicationRecord for use in callbacks to send audit user ids to background jobs.
#   (currently https://github.com/collectiveidea/audited/blob/v5.8.0/lib/audited/audit.rb#L187)
# - the request store functionality hasn't changed: we use RequestStore instead of
#   ActiveSupport::CurrentAttributes to avoid issues with values being reset in tests when
#   executing jobs inline (currently overwriting
#   https://github.com/collectiveidea/audited/blob/v5.8.0/lib/audited.rb#L33)
gem 'audited', '~> 5.8.0'

gem 'aws-actionmailer-ses', '~> 1'
gem 'aws-sdk-s3', '~> 1'
gem 'aws-sdk-ses', '~> 1'
gem 'barnes' # heroku ruby-specific metrics
gem 'bcrypt', '~> 3.1' # password hashing
gem 'bootstrap', '~> 5.3' # pin until major version is handled
gem 'connection_pool', '~> 3.0'
gem 'dartsass-sprockets'
gem 'doorkeeper', '~> 5.9'
gem 'doorkeeper-openid_connect', '~> 2.1'
gem 'exception_notification'
gem 'gon', '~> 8.0'
gem 'haml-rails'
gem 'httparty'
gem 'jquery-fileupload-rails'
gem 'jquery-rails', '~> 4.6'
gem 'jquery-ui-rails-dox-fork', require: 'jquery-ui-rails'
gem 'json', '~> 3.3'
gem 'jwt'
gem 'newrelic_rpm'
gem 'nilify_blanks'
gem 'nokogiri'
gem 'pg', '~> 1.7'
gem 'pg_search'
gem 'prism', '~> 2.3'
gem 'rack-pratchett'
gem 'rails', '~> 8.1.4'
gem 'redis', '~> 6.1'
gem 'request_store', '~> 1.7'
gem 'resque'
gem 'select2-rails'
gem 'sprockets'
gem 'sprockets-rails'
gem 'terser'
gem 'test-unit', '~> 3.8' # required by Heroku for production console
gem 'tinymce-rails', '~> 8.10' # when upgrading, bump cache_suffix in app/assets/javascripts/writable.js
gem 'vernier', '~> 1.13' # sampled request profiling
gem 'will_paginate'

# Replies are stored as cleaned HTML made by these three. After changing a version, run
# `rake replies:backfill_rendered_content` once it's deployed, to update the replies already stored.
gem 'crass', '1.0.10'
gem 'redcarpet', '3.6.1'
gem 'sanitize', '7.0.4'

group :production do
  gem 'puma'
  gem 'rack-attack'
  gem 'rack-cors'
  gem 'rack-timeout', '>= 0.6.0'
  gem 'resque-heroku-signals'
end

group :development do
  gem "brakeman", '~> 8.1.1', require: false
  gem 'haml_lint', '~> 0.78.0', require: false
  gem 'listen'
  gem 'memory_profiler'
  gem 'rack-mini-profiler'
  gem 'rubocop', '~> 1.93.0', require: false
  gem 'rubocop-capybara', '~> 3.1.0', require: false
  gem 'rubocop-factory_bot', '~> 2.28.0', require: false
  gem 'rubocop-performance', '~> 1.27.0', require: false
  gem 'rubocop-rails', '~> 2.38.0', require: false
  gem 'rubocop-rspec', '~> 3.11.0', require: false
  gem 'rubocop-rspec_rails', '~> 2.33.0', require: false
  gem 'rubydex', require: false
  gem 'traceroute'
end

group :development, :test do
  gem 'byebug'
  gem 'database_cleaner'
  gem 'dotenv'
  gem 'parallel_tests'
  gem 'rake', '~> 13.4'
  gem 'rspec-rails'
  gem 'seed_dump', '~> 3.4'
  gem 'test-prof'
end

group :test do
  gem 'capybara'
  gem 'factory_bot_rails'
  gem 'rails-controller-testing'
  gem 'rspec-github', require: false
  gem 'selenium-webdriver'
  gem 'simplecov', '1.3.3'
  gem 'timecop'
  gem 'webmock'
end
