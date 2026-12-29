require "digest"
require "securerandom"

class User < ApplicationRecord
  DEFAULT_GUEST_PASSWORD = "Cragmont!".freeze
  PASSWORD_RESET_EXPIRATION = 48.hours

  has_secure_password validations: false

  default_scope { where(deleted_at: nil) }
  scope :with_deleted, -> { unscope(where: :deleted_at) }
  scope :deleted, -> { with_deleted.where.not(deleted_at: nil) }
  scope :with_admin_role, -> { joins(:roles).where(roles: { slug: Role::SLUGS }).distinct }

  generates_token_for :account_recovery, expires_in: 1.hour do
    [ session_version, deleted_at? ]
  end

  has_one :payout_destination, dependent: :destroy
  has_many :reimbursement_requests, dependent: :destroy
  has_many :campsite_acknowledgments

  has_many :coordinated_trips,
    class_name: "Trip",
    foreign_key: :campsite_coordinator_id,
    dependent: :restrict_with_error,
    inverse_of: :campsite_coordinator
  has_many :registered_campsites,
    class_name: "Campsite",
    foreign_key: :registered_by_id,
    dependent: :nullify,
    inverse_of: :registered_by
  has_many :reimbursed_campsites,
    class_name: "Campsite",
    foreign_key: :registration_reimbursed_by_id,
    dependent: :nullify,
    inverse_of: :registration_reimbursed_by
  has_many :recorded_campsite_reimbursements,
    class_name: "Campsite",
    foreign_key: :registration_reimbursement_recorded_by_id,
    dependent: :nullify,
    inverse_of: :registration_reimbursement_recorded_by
  has_many :campsite_signups, dependent: :restrict_with_error
  has_many :climbing_partner_requests, dependent: :destroy
  has_many :resources, dependent: :destroy
  has_many :day_trip_signups, dependent: :restrict_with_error
  has_many :class_signups, dependent: :restrict_with_error
  has_many :waivers, dependent: :nullify
  has_many :help_requests, dependent: :nullify
  has_many :help_request_replies, dependent: :restrict_with_error
  has_many :created_signup_payments, class_name: "CampsiteSignupPayment", foreign_key: :created_by_id,
    dependent: :nullify, inverse_of: :created_by
  has_many :edited_trip_reports, class_name: "TripReport", foreign_key: :last_edited_by_id,
    dependent: :nullify, inverse_of: :last_edited_by
  has_many :issued_refunds,
    class_name: "CampsiteSignupPaymentRefund",
    foreign_key: :refunded_by_id,
    dependent: :nullify,
    inverse_of: :refunded_by
  has_many :created_trip_payment_requests,
    class_name: "TripPaymentRequest",
    foreign_key: :created_by_id,
    dependent: :nullify,
    inverse_of: :created_by
  has_many :canceled_trip_payment_requests,
    class_name: "TripPaymentRequest",
    foreign_key: :canceled_by_id,
    dependent: :nullify,
    inverse_of: :canceled_by
  has_many :completed_trip_readiness_tasks,
    class_name: "TripReadinessCompletion",
    foreign_key: :completed_by_id,
    dependent: :nullify,
    inverse_of: :completed_by
  has_many :sent_trip_details_emails,
    class_name: "TripDetailsEmail",
    foreign_key: :sent_by_id,
    dependent: :nullify,
    inverse_of: :sent_by
  has_many :user_roles, dependent: :destroy
  has_many :roles, through: :user_roles
  has_many :signed_up_trips, -> { distinct }, through: :campsite_signups, source: :trip
  has_many :signed_up_day_trips, -> { distinct }, through: :day_trip_signups, source: :trip
  has_many :signed_up_classes, -> { distinct }, through: :class_signups, source: :trip

  normalizes :email, with: ->(email) { email.to_s.strip.downcase.presence }

  validates :first_name, :last_name, presence: true
  validates :password, presence: true, on: :create
  validates :email, uniqueness: { case_sensitive: false }, allow_blank: true

  before_update :invalidate_directory_membership
  after_update :cancel_pending_group_changes, if: -> { saved_change_to_member? || saved_change_to_email? || saved_change_to_deleted_at? }
  before_destroy :cancel_pending_group_changes
  before_save :clear_default_password_after_password_change, if: :password_digest_changed?
  before_save :clear_password_reset_token, if: :password_digest_changed?

  def self.find_by_password_reset_token(token)
    return if token.blank?

    user = find_by(password_reset_token_digest: password_reset_token_digest(token))
    return if user.blank?

    user if user.valid_password_reset_token?(token)
  end

  def self.generate_default_password
    SecureRandom.urlsafe_base64(24)
  end

  def full_name
    "#{first_name} #{last_name}"
  end

  # Display only. Short numbers, extensions and international contacts stay as entered.
  def formatted_phone
    parts = phone.to_s.strip.match(/\A(?:\+?1[[:space:].-]*)?\(?([2-9]\d{2})\)?[[:space:].-]*(\d{3})[[:space:].-]*(\d{4})\z/)
    parts ? "(#{parts[1]}) #{parts[2]}-#{parts[3]}" : phone
  end

  def public_name
    "#{first_name} #{last_name.to_s.first}."
  end

  def role_slugs
    if roles.loaded?
      roles.map(&:slug)
    else
      roles.pluck(:slug)
    end
  end

  def has_role?(slug)
    role_slugs.include?(slug.to_s)
  end

  # The historical super_admin slug is Site Admin. Never use it to grant Super Admin.
  def platform_admin?
    has_role?("platform_admin")
  end

  def site_admin_access?
    role_slugs.intersect?(%w[super_admin platform_admin])
  end

  def super_admin?
    has_role?("super_admin")
  end

  def finance_admin?
    has_role?("finance_admin")
  end

  def trip_admin?
    has_role?("trip_admin")
  end

  def technical_admin?
    has_role?("technical_admin")
  end

  def admin_access?
    general_admin_access? || technical_admin?
  end

  def general_admin_access?
    site_admin_access? || finance_admin? || trip_admin? || coordinated_trips.exists?
  end

  # A later reset cannot invalidate a booking, but a new reservation (including
  # one made by an admin) cannot rely on a waiver from before its last reset.
  def current_waiver_for_year(year, booked_at: nil)
    reset_id = booked_at ? WaiverReset.where(created_at: ..booked_at).maximum(:id) : WaiverReset.current_id
    records = waivers.signed.for_year(year)
    records = records.where(waiver_reset_id: reset_id..) if reset_id
    records.with_attached_document.current_first.detect(&:current?)
  end

  def generate_password_reset_token!
    token = SecureRandom.urlsafe_base64(32)

    update!(
      password_reset_token_digest: self.class.password_reset_token_digest(token),
      password_reset_sent_at: Time.current
    )

    token
  end

  def valid_password_reset_token?(token)
    return false if token.blank? || password_reset_token_digest.blank? || password_reset_sent_at.blank?
    return false if password_reset_sent_at < PASSWORD_RESET_EXPIRATION.ago

    ActiveSupport::SecurityUtils.secure_compare(
      password_reset_token_digest,
      self.class.password_reset_token_digest(token)
    )
  end

  def soft_delete!
    with_lock do
      raise ActiveRecord::RecordNotDestroyed if platform_admin? || deleted_at?

      # Email recovery must never restore privileged access or old sessions.
      climbing_partner_requests.destroy_all
      user_roles.destroy_all
      roles.reset
      coordinated_trips.update_all(campsite_coordinator_id: nil, updated_at: Time.current)
      clear_password_reset_token
      update!(deleted_at: Time.current, session_version: session_version + 1)
    end
  end

  def restore!(attributes = {})
    raise ActiveRecord::RecordNotFound unless deleted_at?

    update!(attributes.merge(deleted_at: nil))
  end

  def permanently_delete!
    with_lock do
      raise ActiveRecord::RecordNotFound unless deleted_at? && !platform_admin?

      # Guest accounts and their own registrations belong to other people.
      CampsiteSignup.where(guest_of_signup_id: campsite_signups.select(:id))
        .update_all(guest_of_signup_id: nil, guest_position: nil)
      DayTripSignup.where(guest_of_day_trip_signup_id: day_trip_signups.select(:id))
        .update_all(guest_of_day_trip_signup_id: nil, guest_position: nil)
      campsite_signups.destroy_all
      day_trip_signups.destroy_all
      class_signups.destroy_all
      help_request_replies.destroy_all
      destroy!
    end
  end

  private

  def cancel_pending_group_changes
    CccGroupChange.pending.where(user_id: id).update_all(status: "superseded", updated_at: Time.current)
  end

  def invalidate_directory_membership
    if will_save_change_to_email? || will_save_change_to_deleted_at? || will_save_change_to_member? ||
        (will_save_change_to_directory_membership_status? && directory_membership_status.nil?)
      self.club_email_group_signup = nil
    end
    return unless directory_membership_status.present?

    if will_save_change_to_email? || will_save_change_to_deleted_at?
      self.member = false if directory_membership_status == "matched"
      self.directory_membership_status = nil
    elsif will_save_change_to_member?
      self.directory_membership_status = nil
    end
  end

  def self.password_reset_token_digest(token)
    Digest::SHA256.hexdigest(token.to_s)
  end

  def clear_default_password_after_password_change
    self.default_password = false unless new_record?
  end

  def clear_password_reset_token
    self.password_reset_token_digest = nil
    self.password_reset_sent_at = nil
  end
end
