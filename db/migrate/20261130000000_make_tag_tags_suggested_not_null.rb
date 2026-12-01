class MakeTagTagsSuggestedNotNull < ActiveRecord::Migration[8.1]
  def change
    change_column_null :tag_tags, :suggested, false, false
  end
end
