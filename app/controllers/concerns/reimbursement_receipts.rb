module ReimbursementReceipts
  private

  def send_receipt(submission)
    receipt = submission.receipts_attachments.find(params[:attachment_id])
    return head :not_found unless ReimbursementRequest::RECEIPT_TYPES.include?(receipt.content_type)

    send_data receipt.download, type: receipt.content_type, filename: receipt.filename.to_s, disposition: :inline
  end
end
