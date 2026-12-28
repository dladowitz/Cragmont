class ReimbursementSubscription < ApplicationRecord
  belongs_to :user
  enum :inbox, %w[campsite_review finance campsite_cancellation].index_with(&:itself)

  def self.eligible?(user, inbox)
    return false unless user && !user.deleted_at? && URI::MailTo::EMAIL_REGEXP.match?(user.email)

    policy = ReimbursementRequestPolicy.new(user, ReimbursementRequest)
    case inbox
    when "campsite_cancellation" then TripPolicy.new(user, Trip).view_campsite_cancellations?
    when "campsite_review" then policy.manage_campsite_notifications?
    when "finance" then policy.index?
    else false
    end
  end

  def self.reviewers(inbox)
    User.with_admin_role.preload(:roles).order(:first_name, :last_name, :id).select { |user| eligible?(user, inbox) }
  end

  def self.notify(submission)
    return unless submission.pending?

    inbox = submission.ready_for_payment? ? "finance" : "campsite_review"
    where(inbox: inbox).preload(user: :roles).each do |subscription|
      next unless eligible?(subscription.user, inbox)

      ReimbursementReviewMailer.new_request(submission.id, subscription.id).deliver_later
    end
  end
end
