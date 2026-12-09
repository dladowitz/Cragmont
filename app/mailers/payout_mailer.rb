class PayoutMailer < ApplicationMailer
  def destination_changed(user)
    @user = user
    mail to: user.email, subject: "Your Cragmont payout destination changed"
  end

  def reimbursement_account_updated(user, wallet, encrypted_identifier)
    @user = user
    @payment_method = PayoutDestination::WALLETS.fetch(wallet)
    @identifier = PayoutDestination.type_for_attribute("identifier").deserialize(encrypted_identifier)
    mail to: user.email, subject: "Your Cragmont payout information was updated"
  end

  def reimbursement_account_removed(user)
    @user = user
    mail to: user.email, subject: "Your Cragmont reimbursement account was removed"
  end

  def reimbursement_status(notice)
    @attempt = notice.campsite_reimbursement_attempt
    @status = notice.status
    mail to: @attempt.recipient.email, subject: @status == "succeeded" ? "Your Cragmont reimbursement was paid" : "Update on your Cragmont reimbursement"
  end
end
