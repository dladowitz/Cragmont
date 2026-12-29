class AddClubEmailGroupSignupToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :club_email_group_signup, :string
  end
end
