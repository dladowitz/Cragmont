class ResourcesController < ApplicationController
  before_action :require_resource_login, except: %i[index show]
  before_action :authorize_editor, only: %i[preview image]
  before_action :set_resource, only: %i[edit update destroy]

  def index
    @category = params[:category]
    @resources = Resource.where(category: @category).includes(:user).newest_first
  end

  def show
    @resource = Resource.includes(:user).find_by!(id: params[:id], category: params[:category], kind: "article")
  end

  def new
    @resource = current_user.resources.build(kind: "link", category: params[:category].presence_in(Resource::CATEGORIES.keys))
    authorize @resource
  end

  def image
    reference = ResourceImages.upload(params[:image], current_user)
    if reference
      render json: { reference: reference }
    else
      render json: { error: "Choose a valid PNG or JPEG image." }, status: :unprocessable_entity
    end
  rescue ArticleImage::LimitExceeded => error
    render json: { error: error.message }, status: :unprocessable_entity
  end

  def preview
    body = params[:body].to_s.encode("UTF-8")
    return head :unprocessable_entity if body.length > Resource::BODY_MAX

    render html: helpers.render_resource_article(@resource, body: body, editor: current_user)
  end

  def create
    @resource = current_user.resources.build(resource_params)
    authorize @resource

    if save_resource
      redirect_to resource_category_path(@resource.category), notice: "On belay! Your resource is up."
    else
      flash.now[:alert] = "Whipper! A few fields need another look."
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    @resource.assign_attributes(resource_params)
    if save_resource
      redirect_to resource_category_path(@resource.category), notice: "On belay! Your changes are up."
    else
      flash.now[:alert] = "Whipper! A few fields need another look."
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @resource.destroy!
    redirect_to resource_category_path(@resource.category), notice: "Resource deleted.", status: :see_other
  end

  private

  def authorize_editor
    if params[:resource_id].present?
      @resource = Resource.find(params[:resource_id])
      authorize @resource, :update?
    else
      @resource = current_user.resources.build
      authorize @resource, :create?
    end
  end

  def save_resource
    ResourceImages.new(@resource, current_user, @resource.article? ? @resource.body : nil).save
  end

  def require_resource_login
    return if user_signed_in?

    return_to = %w[new edit].include?(action_name) ? request.fullpath : new_resource_path
    redirect_to new_session_path(return_to: return_to), alert: "Tie in first: log in to submit a resource."
  end

  def set_resource
    @resource = Resource.find(params[:id])
    authorize @resource
  end

  def resource_params
    params.require(:resource).permit(:category, :kind, :title, :url, :body)
  end
end
