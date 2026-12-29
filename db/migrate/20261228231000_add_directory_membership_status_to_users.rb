class AddDirectoryMembershipStatusToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :directory_membership_status, :string
  end
end
