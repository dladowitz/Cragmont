class CccGroupChange < ApplicationRecord
  belongs_to :requested_by, -> { with_deleted }, class_name: "User", optional: true
  scope :pending, -> { where(status: "pending") }

  after_create_commit :schedule, if: -> { status == "pending" }

  def self.fingerprint(email)
    OpenSSL::HMAC.hexdigest("SHA256", Rails.application.key_generator.generate_key("ccc group change"), email.to_s)
  end

  def self.record!(user, admin)
    create!(user_id: user.id, requested_by_id: admin.id, add_member: user.member?,
      address_fingerprint: fingerprint(user.email), status: CccGroupWriter.writes_enabled? ? "pending" : "disabled")
  end

  def current_for?(user)
    user && user.member? == add_member && address_fingerprint == self.class.fingerprint(user.email) &&
      created_at > 15.minutes.ago && UserPolicy.new(User.find_by(id: requested_by_id), user).update?
  end

  def schedule(wait: 0)
    return if CccGroupChangeJob.set(wait: wait).perform_later(id)

    queue_failed
  rescue StandardError
    queue_failed
  end

  private

  def queue_failed
    self.class.pending.where(id: id).update_all(status: "queue_failed", updated_at: Time.current)
  end
end
