class PayoutMailer < ApplicationMailer
  def destination_changed(user, previous = nil, current = nil, admin: false)
    @user = user
    @previous = describe_settings(previous)
    @current = describe_settings(current)
    @admin = admin
    @change = if previous && current
      "updated"
    elsif current
      "added"
    elsif previous
      "removed"
    else
      "changed"
    end
    subject = if admin && current
      "Your Cragmont payout information was updated"
    else
      "Your Cragmont reimbursement account was #{@change}"
    end
    mail to: user.email, subject: subject
  end

  # Older delivery jobs were queued with separate admin mailer actions.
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

  private

  def describe_settings(settings)
    return unless settings

    wallet = settings.fetch(:wallet)
    type = PayoutDestination::RECIPIENT_TYPES.fetch(wallet).fetch(settings.fetch(:recipient_type), "PayPal ID")
    identifier = PayoutDestination.type_for_attribute("identifier").deserialize(settings.fetch(:ciphertext))
    display = PayoutDestination.display_identifier(identifier, settings.fetch(:recipient_type))
    "#{PayoutDestination::WALLETS.fetch(wallet)}: #{display} (#{type})"
  end
end
