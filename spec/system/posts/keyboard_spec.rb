# frozen_string_literal: true
RSpec.describe "Using a thread with the keyboard", :js do
  let(:user) { create(:user, default_editor: 'html') }
  let!(:character) { create(:character, user: user, name: "Test Character") }

  before(:each) { login(user) }

  scenario "User opens the thread menu" do
    visit post_path(create(:post))
    find_by_id('post-menu').send_keys(:enter)
    expect(page).to have_selector('#post-menu-box', visible: :visible)
    find_by_id('post-menu').send_keys(:space)
    expect(page).to have_selector('#post-menu-box', visible: :hidden)
  end

  scenario "User joins a thread and chooses a character" do
    visit post_path(create(:post))
    find('.info', text: 'Join Thread').send_keys(:enter)
    expect(page).to have_selector('#post-editor')
    find_by_id('swap-character').send_keys(:enter)
    expect(page).to have_selector('#character-selector', text: 'Choose Character')
  end

  scenario "User switches to a recent character and edits their author notes" do
    thread = create(:post, user: user)
    create(:reply, post: thread, user: user, character: character)
    create(:reply, post: thread, user: user)
    visit post_path(thread)
    find('.char-access-icon[title="Test Character"]').send_keys(:enter)
    expect(page).to have_selector('#post-editor .post-character', text: 'Test Character')
    find('.edit-private-notes').send_keys(:space)
    expect(page).to have_field('post_private_note')
  end
end
