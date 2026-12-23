class AddSessionVersionToUsers < ActiveRecord::Migration[8.1]
  # Bumped by "Log out everywhere else": logins (sessions, remember-me cookies, API tokens) carry the version they
  # were made with, and one with an older version no longer counts.
  def change
    add_column :users, :session_version, :integer, default: 0, null: false
  end
end
