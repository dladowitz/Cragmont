class CampsiteReimbursement < ApplicationRecord
  belongs_to :campsite
  has_many :attempts, -> { order(id: :desc) }, class_name: "CampsiteReimbursementAttempt", inverse_of: :campsite_reimbursement

  def current_attempt
    attempts.first
  end
end
