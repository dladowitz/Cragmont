class ClubEmailGroupSignupJob < ApplicationJob
  def self.schedule(user_id)
    return if perform_later(user_id)

    mark_failed(user_id)
  rescue StandardError
    mark_failed(user_id)
  end

  def self.mark_failed(user_id)
    User.where(id: user_id, club_email_group_signup: "pending").update_all(club_email_group_signup: "failed")
  end

  def perform(user_id)
    retry_later = User.transaction do
      user = User.lock.find_by(id: user_id, club_email_group_signup: "pending")
      next false unless user
      if user.member? || user.directory_membership_status != "not_found" || user.created_at <= 15.minutes.ago
        user.update_columns(club_email_group_signup: nil)
        next false
      end

      result = group.apply(user.email, add: true)
      next true if result == :retry && executions < 3

      success = %i[added already_present].include?(result)
      user.update_columns(club_email_group_signup: success ? "completed" : "failed")
      false
    end
    retry_job wait: executions.minutes if retry_later
  end

  private

  def group
    ClubEmailGroup.new
  end
end
