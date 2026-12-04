# frozen_string_literal: true
module Concealable
  extend ActiveSupport::Concern

  # Strictness ranking, most to least restrictive: compare positions in this list (lower index = stricter).
  PRIVACY_ORDERING = %w[private access_list full_accounts registered public].freeze
  # Integers stored in the privacy columns (the enum mapping); not an order: don't compare them.
  # 3 used to be used as registered but was updated to full_accounts
  # with the release of read-only accounts to avoid a db migration.
  PRIVACY_VALUES = {
    public: 0,
    private: 1,
    access_list: 2,
    full_accounts: 3, # registered accounts that are not read-only
    registered: 4, # all registered accounts, both full and read-only
  }.freeze

  included do
    enum :privacy, PRIVACY_VALUES, prefix: true

    def visible_to?(user)
      # does not support access lists at this time
      return true if privacy_public?
      return false unless user
      return true if privacy_registered?
      return false if user.read_only?
      return true if privacy_full_accounts?
      return true if user.admin?
      user.id == user_id
    end
  end
end
