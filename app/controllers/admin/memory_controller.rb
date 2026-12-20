class Admin::MemoryController < Admin::BaseController
  def show
    authorize ProcessMemory
    @active = MemoryRecording.active.first
    @recordings = MemoryRecording.timed.with_storage_bytes.order(started_at: :desc).load
    @storage = DatabaseStorage.measure
  end

  def update_limit
    authorize ProcessMemory, :manage?
    limit = DatabaseStorage.bytes(params[:amount], params[:unit])
    if limit
      SiteSetting.current.update!(database_limit_bytes: limit)
      redirect_to admin_memory_path(anchor: "storage"), notice: "Database storage limit saved.", status: :see_other
    else
      redirect_to admin_memory_path(anchor: "storage"), alert: "Enter a positive plan limit and select its unit.", status: :see_other
    end
  end

  def clear_limit
    authorize ProcessMemory, :manage?
    SiteSetting.current.update!(database_limit_bytes: nil)
    redirect_to admin_memory_path(anchor: "storage"), notice: "Reference limit restored to 1 GB.", status: :see_other
  end

  def sample
    authorize ProcessMemory
    render json: MemoryRecording.snapshot
  end
end
