class CreateReimbursementRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :reimbursement_requests do |t|
      t.references :user, null: false, foreign_key: true
      t.references :campground, null: false, foreign_key: true
      t.date :arrival_date, null: false
      t.date :checkout_date, null: false
      t.string :registration_number
      t.decimal :fees_paid, precision: 12, scale: 2, null: false
      t.timestamps
    end
  end
end
