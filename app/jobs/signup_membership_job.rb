class SignupMembershipJob < ApplicationJob
  def self.schedule(user)
    return if perform_later(user.id)

    pending.where(id: user.id).update_all(directory_membership_status: "unavailable", club_email_group_signup: nil)
  rescue StandardError
    Rails.logger.warn("Signup directory check could not be queued")
    pending.where(id: user.id).update_all(directory_membership_status: "unavailable", club_email_group_signup: nil)
  end

  def self.pending
    User.where(directory_membership_status: "pending", member: false)
  end

  def perform(user_id)
    user = self.class.pending.find_by(id: user_id)
    return unless user

    result = directory.lookup(user.email)
    if result == :unavailable && executions < 3
      return retry_job wait: executions.minutes
    end

    # Compare and update atomically after the network call. A manual decision,
    # deletion or address change takes precedence over any outstanding reply.
    enroll = User.transaction do
      current = self.class.pending.lock.find_by(id: user.id, email: user.email)
      next false unless current

      requested = current.club_email_group_signup == "requested"
      subscribe = requested && result == :absent
      current.update_columns(
        member: result == :matched, directory_membership_status: result == :absent ? "not_found" : result.to_s,
        club_email_group_signup: subscribe ? "pending" : nil, updated_at: Time.current
      )
      subscribe
    end
    ClubEmailGroupSignupJob.schedule(user.id) if enroll
  end

  private

  def directory
    CccMembersDirectory.new
  end
end
