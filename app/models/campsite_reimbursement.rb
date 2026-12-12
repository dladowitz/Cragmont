class CampsiteReimbursement < ApplicationRecord
  belongs_to :campsite, optional: true
  belongs_to :reimbursement_request, optional: true
  has_many :attempts, -> { order(id: :desc) }, class_name: "CampsiteReimbursementAttempt", inverse_of: :campsite_reimbursement

  validates :reimbursement_request, presence: true, unless: :campsite_id?

  def payment_request
    reimbursement_request || campsite&.reimbursement_request
  end

  def current_attempt
    attempts.first
  end
end
