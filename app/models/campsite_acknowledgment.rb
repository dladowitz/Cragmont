# Earlier personal checkmarks are historical hints, never proof of a ledger payment.
class CampsiteAcknowledgment < ApplicationRecord
  belongs_to :user
  belongs_to :campsite
  belongs_to :payer, class_name: "User", optional: true

  def readonly?
    true
  end

  def payment_method_label
    CampsiteReimbursementAttempt::METHODS[payment_method]
  end
end
