# frozen_string_literal: true
namespace :icons do
  desc "Switch http:// icon URLs to https:// where the https address serves an image. Only reports unless APPLY=1."
  task https: :environment do
    Icon::HttpsUpgrade.new(apply: ENV['APPLY'] == '1').run
  end
end
