class Admin::MemoryRecordingsController < Admin::BaseController
  def create
    authorize ProcessMemory, :manage?
    duration = params[:hours]
    return head :unprocessable_entity unless duration == "ongoing" || MemoryRecording::HOURS.map(&:to_s).include?(duration)

    recording = MemoryRecording.start!(duration == "ongoing" ? :ongoing : duration.to_i)
    if recording
      MemoryRecording.capture
      MemoryRecorder.start unless Rails.env.test?
      redirect_to admin_memory_path, status: :see_other
    else
      redirect_to admin_memory_path, alert: "A server recording is already in progress.", status: :see_other
    end
  end

  def disable
    authorize ProcessMemory, :manage?
    MemoryRecording.transaction do
      recording = MemoryRecording.active.lock.find_by(id: params[:recording_id])
      recording&.update!(stopped_at: Time.current)
      PAGE_TIMINGS.stop if recording
    end
    redirect_to admin_memory_path, status: :see_other
  end

  def show
    authorize ProcessMemory, :show?
    @recording = MemoryRecording.timed.find(params[:id])
    respond_to do |format|
      format.html { render "admin/memory/show" }
      format.json do
        rows = @recording.memory_samples.order(:slot).pluck(:captured_at, :reading)
        render json: { started: (@recording.started_at.to_f * 1000).round, ends: ((@recording.stopped_at || @recording.ends_at).to_f * 1000).round,
          readings: rows.map { |time, reading| [ (time.to_f * 1000).round, reading ] } }
      end
    end
  end

  def destroy
    authorize ProcessMemory, :manage?
    MemoryRecording.timed.find(params[:id]).destroy!
    redirect_to admin_memory_path(anchor: "recordings"), notice: "Recording and its samples deleted.", status: :see_other
  end
end
