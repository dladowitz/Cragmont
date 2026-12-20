class Admin::PermissionsController < Admin::BaseController
  def index
    authorize :permission
  end
end
