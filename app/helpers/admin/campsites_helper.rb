module Admin::CampsitesHelper
  def reimbursement_payment_method_label(campsite, attempt: campsite.reimbursement_attempt)
    if attempt
      label = attempt.method_label
      return "#{label} - Member-reported" if attempt.member_reported?
      return "#{label} - Via Site" if attempt.automated? && attempt.succeeded?

      manually_sent = !attempt.automated?
    else
      label = campsite.registration_reimbursement_method_label
      manually_sent = campsite.registration_reimbursed? && campsite.registration_reimbursement_method.present?
    end

    manually_sent ? "#{label} - Manually Sent" : label
  end
end
