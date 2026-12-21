class Admin::HowTosController < Admin::BaseController
  include HowToDownloads

  before_action :load_how_to, except: %i[index new create]

  rescue_from ActiveRecord::StaleObjectError do
    redirect_to edit_admin_how_to_path(@how_to), alert: "Another editor changed this article. Review the latest article before trying again."
  end

  def index
    @how_tos = guide_collection.search(params[:q].to_s)
    render partial: "results" if request.xhr?
  end

  def show
    raise ActiveRecord::RecordNotFound unless @how_to.published?

    @content = @how_to.content
  end

  def preview
    @content = @how_to.content
    render :show
  end

  def image
    no_store
    send_data @how_to.image_bytes(params[:image_id]), type: "image/png", disposition: "inline"
  end

  def new
    @how_to = guide_collection.new(content: { "steps" => [ {} ] })
    render :edit
  end

  def edit
  end

  def create
    @how_to = guide_collection.new
    update
  end

  def update
    data = params.require(:how_to).permit(:title, :version, permissions: [], steps: %i[text image_id remove upload])
    draft = params[:intent] == "save_as_draft" && @how_to.persisted?
    @how_to.save_content!(title: data[:title], permissions: data[:permissions], version: data[:version],
      steps: data.fetch(:steps, {}).values, set_to_draft: draft)
    return render json: { edit_url: edit_admin_how_to_path(@how_to) } if draft

    redirect_to article_path, notice: "On belay! Article saved.", status: :see_other
  rescue ActiveRecord::StaleObjectError, ActiveRecord::RecordNotFound
    raise unless draft

    render json: { error: "Another editor changed this article. Review it in a new tab before trying again." }, status: :conflict
  rescue ActiveRecord::RecordInvalid => error
    return render json: { error: error.record.errors.full_messages.to_sentence }, status: :unprocessable_entity if draft

    @how_to.content["steps"] << {} if @how_to.content["steps"].empty?
    render :edit, status: :unprocessable_entity
  end

  def duplicate
    copy = @how_to.duplicate_as_draft!
    redirect_to edit_admin_how_to_path(copy), notice: "On belay! Your draft copy is ready.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound, HowToImage::StorageError
    redirect_to article_path, alert: "Couldn’t copy the article and all its screenshots. No draft was created.", status: :see_other
  end

  def publish
    change_status { @how_to.publish!(version: params.require(:version)) }
  end

  def move_to_draft
    change_status { @how_to.move_to_draft!(version: params.require(:version)) }
  end

  private

  def guide_collection
    @public_guides = params[:section] == "public"
    @public_guides ? HowTo.public_guides : HowTo.admin_guides
  end

  def article_path
    @how_to.published? ? admin_how_to_path(@how_to) : preview_admin_how_to_path(@how_to)
  end

  def change_status
    yield
    if params[:editor] && request.format.turbo_stream?
      render turbo_stream: turbo_stream.replace("how-to-status", partial: "editor_status")
    else
      redirect_to article_path, notice: "Article #{@how_to.published? ? 'published' : 'set to draft'}.", status: :see_other
    end
  rescue ActiveRecord::RecordInvalid, ActiveRecord::StaleObjectError => error
    message = error.is_a?(ActiveRecord::StaleObjectError) ? "Another editor changed this article. Review it in a new tab." : error.record.errors.full_messages.to_sentence
    if params[:editor] && request.format.turbo_stream?
      render turbo_stream: turbo_stream.update("how-to-status-error", message), status: :unprocessable_entity
    else
      redirect_to edit_admin_how_to_path(@how_to), alert: message
    end
  end

  def load_how_to
    @how_to = HowTo.find(params[:id])
  end
end
