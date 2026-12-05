# frozen_string_literal: true
namespace :users do
  desc "Wrap legacy SHA1 password hashes in bcrypt (see User#wrap_legacy_hash!). Only counts them unless APPLY=1. Back up first: it can't be undone."
  task wrap_legacy_hashes: :environment do
    scope = User.where.not("crypted LIKE '$2%'").where.not('crypted LIKE ?', "#{User::WRAPPED_LEGACY_PREFIX}%")
    puts "#{scope.count} accounts have a legacy hash"
    next unless ENV['APPLY'] == '1'

    wrapped = 0
    scope.find_each do |user|
      wrapped += 1 if user.wrap_legacy_hash!
      puts "  #{wrapped}" if (wrapped % 100).zero?
    end
    puts "Wrapped #{wrapped}."
  end
end
