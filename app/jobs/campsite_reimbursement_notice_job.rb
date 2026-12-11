class CampsiteReimbursementNoticeJob < ApplicationJob
  def perform(notice_id)
    notice = CampsiteReimbursementNotice.find_by(id: notice_id)
    return unless notice

    notice.with_lock do
      return if notice.delivered_at

      attempt = notice.campsite_reimbursement_attempt
      if attempt.status == notice.status && attempt.recipient&.email.present?
        PayoutMailer.reimbursement_status(notice).deliver_now
      end
      notice.update!(delivered_at: Time.current)
    end
  end
end
