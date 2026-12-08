class PayoutMailer < ApplicationMailer
  def destination_changed(user)
    @user = user
    mail to: user.email, subject: "Your Cragmont payout destination changed"
  end

  def reimbursement_status(notice)
    @attempt = notice.campsite_reimbursement_attempt
    @status = notice.status
    mail to: @attempt.recipient.email, subject: @status == "succeeded" ? "Your Cragmont reimbursement was paid" : "Update on your Cragmont reimbursement"
  end
end
