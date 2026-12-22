class Admin::WaiverVersionsController < Admin::BaseController
  before_action :authorize_versions
  before_action :set_version, only: %i[show edit update pdf document documents publish]
  rescue_from ActiveRecord::RecordNotUnique, ActiveRecord::StaleObjectError, with: :stale_version

  def index
    @versions = WaiverVersion.newest.select(:id, :major, :minor, :description, :published_at, :publisher_name).to_a
    @latest = @versions.find(&:published?)
    @pending_minor = @versions.find { |version| !version.published? && version.major == @latest.major }
    @current_year_version = WaiverVersion.for_year(Date.current.year) if Date.current.year < WaiverVersion::V2_START_YEAR
    if policy(Waiver).manage?
      @last_reset = WaiverReset.order(:id).last
      @current_year_signers = Waiver.signed.for_year(Date.current.year).joins(:document_attachment)
        .where(waiver_reset_id: @last_reset&.id).distinct.count(:user_id)
    end
  end

  def show
    return unless @version.published?

    @latest = WaiverVersion.published.newest.first!
    @superseded = @version != @latest
    @pending_minor = WaiverVersion.drafts.find_by(major: @version.major) unless @superseded
  end

  def create
    base = WaiverVersion.published.find(params[:base_id])
    draft = WaiverVersion.start_draft!(base, major_release: params[:kind] == "major")
    redirect_to edit_admin_waiver_version_path(draft), status: :see_other
  end

  def edit
  end

  def update
    if @version.update_draft(version_params, uploader: current_user)
      redirect_to admin_waiver_version_path(@version), status: :see_other, notice: "On belay! #{@version.number} saved as a draft."
    else
      render :edit, status: :unprocessable_entity
    end
  rescue ActiveRecord::StaleObjectError
    @conflict = true
    @version.errors.add(:base, "Someone saved a newer draft. Your edits are shown below. Open the latest copy in another tab to compare before saving.")
    render :edit, status: :conflict
  end

  def publish
    @version.publish!(current_user, expected_lock: params.require(:lock_version).to_i)
    redirect_to admin_waiver_version_path(@version), status: :see_other,
      notice: "#{@version.number} published. Existing signatures remain valid."
  rescue ActiveRecord::RecordInvalid => error
    redirect_to admin_waiver_version_path(@version), status: :see_other,
      alert: error.record.errors.full_messages.to_sentence
  end

  def reset
    WaiverReset.issue!(current_user, params.require(:previous_reset).to_i)
    redirect_to admin_waiver_versions_path, status: :see_other,
      notice: "Participants will sign again at their next signup. All signed copies are still on file."
  rescue ActiveRecord::StaleObjectError
    redirect_to admin_waiver_versions_path, status: :see_other, alert: "Another reset already took effect. No further changes were made."
  end

  def preview
    render html: WaiverMarkdown.new(params[:body], preview: true).html
  end

  def people
    no_store
    query = params[:q].to_s.squish
    return render json: [] if query.empty?

    matches = User.select(:id, :first_name, :last_name, :email)
      .where("concat_ws(' ', first_name, last_name) ILIKE :term OR email ILIKE :term", term: "%#{User.sanitize_sql_like(query)}%")
      .order(:first_name, :last_name, :id).limit(10)
    render json: matches.map { |user| { id: user.id, name: user.full_name, email: user.email } }
  end

  def pdf
    send_data WaiverPdf.preview(@version), type: "application/pdf", disposition: "inline",
      filename: "Cragmont-#{@version.number}-preview.pdf"
  end

  def documents
    return redirect_to edit_admin_waiver_version_path(@version), status: :see_other unless @version.published?

    uploads = params.permit(document_uploads: []).fetch(:document_uploads, []).compact_blank
    if @version.append_documents(uploads, uploader: current_user)
      flash[:notice] = "On belay! Supporting documents added to #{@version.number}."
    else
      flash[:alert] = @version.errors.full_messages.to_sentence
    end
    redirect_to admin_waiver_version_path(@version, anchor: "waiver-documents"), status: :see_other
  end

  def document
    file = @version.supporting_documents.find(params[:document_id]).file
    send_data file.download, filename: file.filename.to_s, type: file.content_type, disposition: :attachment
  rescue ActiveStorage::FileNotFoundError
    redirect_to admin_waiver_version_path(@version), alert: "This supporting document is unavailable."
  end

  private

  def authorize_versions
    authorize Waiver, %w[index show pdf document].include?(action_name) ? :history? : :manage?
  end

  def set_version
    @version = WaiverVersion.find(params[:id])
    stale_version if @version.published? && %w[edit update publish].include?(action_name)
  end

  def version_params
    fields = %i[description acknowledgement release lock_version]
    collections = { reviewer_ids: [], document_uploads: [], remove_document_ids: [] }
    if @version.major_release?
      fields << :legal_cost
      collections[:author_ids] = []
      collections[:lawyer_contacts] = WaiverVersion::LAWYER_FIELDS
    end
    attributes = params.require(:waiver_version).permit(*fields, collections)
    attributes.require(:lock_version)
    attributes
  end

  def stale_version
    redirect_to admin_waiver_versions_path, status: :see_other,
      alert: "This version changed while you were working. Review the latest copy before continuing."
  end
end
