class CampsiteReimbursementAttempt < ApplicationRecord
  ACTIVE_STATUSES = %w[queued processing unclaimed held blocked].freeze
  CLOSED_STATUSES = %w[succeeded failed returned canceled superseded retracted].freeze
  NOTIFIABLE_STATUSES = %w[succeeded unclaimed returned blocked failed].freeze
  MANUAL_METHODS = PayoutDestination::WALLETS.merge("other" => "Other").freeze
  METHODS = MANUAL_METHODS.merge("check" => "Check", "stripe" => "Stripe").freeze

  belongs_to :campsite_reimbursement, inverse_of: :attempts
  belongs_to :recipient, class_name: "User", optional: true
  belongs_to :initiated_by, -> { with_deleted }, class_name: "User", optional: true
  belongs_to :manual_sender, -> { with_deleted }, class_name: "User", optional: true
  has_many :notices, class_name: "CampsiteReimbursementNotice"

  encrypts :destination_identifier, key_provider: PayoutIdentifierEncryption

  scope :automated, -> { where(source: "paypal") }
  scope :active, -> { where(status: ACTIVE_STATUSES) }
  validates :status, inclusion: { in: ACTIVE_STATUSES + CLOSED_STATUSES }
  validates :source, inclusion: { in: %w[manual paypal member_reported] }
  validates :method, inclusion: { in: METHODS.keys }
  validates :amount_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :completed_at, presence: true, if: :succeeded?
  validates :paypal_recipient_type, exclusion: { in: %w[PAYPAL_ME] }, if: :automated?, on: :create
  validates :manual_sender, presence: true, on: :create, unless: :automated?
  validates :manual_reference, length: { maximum: 255 }

  after_save :sync_request_status, if: :saved_change_to_status?

  def member_reported?
    source == "member_reported"
  end

  def retracted?
    member_reported? && status == "retracted"
  end

  def automated?
    source == "paypal"
  end

  def club_expense?
    expense_date.present?
  end

  def reimbursement_description
    if club_expense?
      "Club expense reimbursement for #{expense_description} on #{expense_date.to_fs(:long)}."
    else
      "Campsite reimbursement for #{trip_name}, #{site_label}."
    end
  end

  def active?
    status.in?(ACTIVE_STATUSES)
  end

  def succeeded?
    status == "succeeded"
  end

  def completed_on
    # Manual reimbursements store an entered calendar date, not a payment instant.
    automated? ? PacificTime.date(completed_at) : completed_at&.to_date
  end

  def method_label
    METHODS.fetch(method)
  end

  def masked_destination
    PayoutDestination.mask(destination_identifier, recipient_type)
  end

  def recipient_type
    PayoutDestination.recipient_type(method, venmo_recipient_type:, paypal_recipient_type:)
  end

  def status_label
    return "Member report withdrawn" if retracted?
    return "Member report corrected" if member_reported? && status == "superseded"
    return "Reimbursed · Member-reported" if member_reported? && succeeded?
    return "Reimbursed" if succeeded?
    return "Needs reconciliation" if failure_code.in?(%w[SUBMISSION_UNCONFIRMED SUBMISSION_MISMATCH])

    status.humanize
  end

  def failure_message
    case failure_code
    when "INSUFFICIENT_FUNDS", "INSUFFICIENT_FUNDS_FOR_PAYOUT"
      "The PayPal balance could not cover this payout. Add funds and review again, or record an external payment."
    when "SUBMISSION_UNCONFIRMED", "SUBMISSION_MISMATCH"
      "Confirm the outcome in PayPal. Another payment is blocked while the outcome is uncertain."
    when "REQUEST_UNCONFIRMED"
      "Payout canceled because the request was no longer pending or fully confirmed."
    when "RECIPIENT_REMOVED"
      "The recipient deleted their Cragmont account before the payout was submitted."
    when *PaypalPayoutsClient::SANDBOX_ERRORS.keys
      PaypalPayoutsClient::SANDBOX_ERRORS.fetch(failure_code)
    when "VALIDATION_ERROR"
      PaypalPayoutsClient.sandbox_warning(method, recipient_type, environment: paypal_environment) ||
        "PayPal rejected the #{method_label} payout."
    when /\A[A-Z0-9_]+\z/
      "PayPal reported #{failure_code}."
    end
  end

  private

  def sync_request_status
    reopening = saved_change_to_status?(from: "succeeded") && (status == "returned" || retracted?)
    return unless succeeded? || reopening

    request = campsite_reimbursement.payment_request
    return unless request

    requests = ReimbursementRequest.where(id: request.id)
    if succeeded?
      requests.pending.update_all(status: "paid", updated_at: Time.current)
    else
      requests.paid.update_all(status: "pending", updated_at: Time.current)
    end
  end
end
