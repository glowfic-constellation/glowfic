RSpec.describe "Suggesting tags" do
  def relogin_as(user)
    page.driver.submit :delete, logout_path, {}
    login(user)
  end

  scenario "A reader suggests a tag and the author accepts it" do
    author = create(:user, username: 'author')
    reader = create(:user, username: 'reader')
    post = create(:post, user: author, subject: 'Sample post')
    tag = create(:label, name: 'Bar Fight')

    login(reader)
    visit stats_post_path(post)
    click_link 'Suggest a tag'

    select 'Label', from: 'tag_suggestion_tag_type'
    fill_in 'tag_suggestion_tag_name', with: 'Bar Fight'
    fill_in 'tag_suggestion_note', with: 'There is a bar fight in chapter two.'
    click_button 'Suggest'

    expect(page).to have_text('Suggestion recorded. The post author will review it.')

    relogin_as(author)
    visit tag_suggestions_path

    row = find('tr', text: 'Bar Fight')
    within(row) do
      expect(page).to have_text('reader')
      expect(page).to have_text('There is a bar fight in chapter two.')
      click_button 'Apply'
    end

    expect(page).to have_text('Tag Bar Fight applied.')
    expect(post.reload.labels).to eq([tag])
  end

  scenario "A declined tag cannot be suggested again until the author allows it" do
    author = create(:user)
    reader = create(:user)
    other_reader = create(:user)
    post = create(:post, user: author)
    tag = create(:label, name: 'Declined')
    suggestion = TagSuggestion.create!(post: post, user: reader, tag: tag)

    login(author)
    visit tag_suggestions_path
    within('tr', text: 'Declined') { click_button 'Decline' }
    expect(page).to have_text('It cannot be suggested on this post again.')

    relogin_as(other_reader)
    visit new_post_tag_suggestion_path(post)
    select 'Label', from: 'tag_suggestion_tag_type'
    fill_in 'tag_suggestion_tag_name', with: 'Declined'
    expect { click_button 'Suggest' }.not_to change { TagSuggestion.count }
    # The reader is not told the tag was declined.
    expect(page).to have_text('Suggestion recorded. The post author will review it.')

    relogin_as(author)
    visit tag_suggestions_path
    within('tr', text: 'Declined') { click_button 'Permit again' }
    expect(page).to have_text('may be suggested again')
    expect(TagSuggestion.find_by(id: suggestion.id)).to be_nil
  end

  scenario "An author fixes the capitalization of a proposed tag before applying it" do
    author = create(:user)
    post = create(:post, user: author)
    suggestion, _outcome = TagSuggestion.submit(post: post, user: create(:user), tag_type: 'Label', tag_name: 'bar fight')

    login(author)
    visit tag_suggestions_path

    fill_in "tag_name_#{suggestion.id}", with: 'Bar Fight'
    click_button 'Apply'

    expect(page).to have_text('Tag Bar Fight applied.')
    expect(post.reload.labels.map(&:name)).to eq(['Bar Fight'])
  end
end
