class Admin::WaiversController < Admin::BaseController
  def index
    authorize Waiver
    @signers = Waiver.signed.current_first
      .select(:id, :user_id, :signer_key, :signer_email, :waiver_signer_name, :waiver_year,
        :waiver_version_id, :waiver_signed_at)
      .includes(:user, :waiver_version, :document_attachment)
      .group_by(&:signer_key).values.sort_by { |copies| copies.first.waiver_signer_name.to_s.downcase }
  end

  def backup
    authorize Waiver
    send_file_headers! filename: "cragmont-waivers-#{Date.current}.zip", type: "application/zip"
    self.response_body = WaiverBackup.new
  end

  def show
    authorize Waiver
    waiver = Waiver.signed.find(params[:id])
    raise ActiveStorage::FileNotFoundError unless waiver.document.attached?

    send_data waiver.document.download, filename: waiver.document.filename.to_s, type: "application/pdf", disposition: "inline"
  rescue ActiveStorage::FileNotFoundError
    return head :not_found if request.format.pdf?

    redirect_to admin_waivers_path, alert: "The original PDF is unavailable. The signing record is still on file."
  end
end
