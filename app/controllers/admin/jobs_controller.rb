class Admin::JobsController < Admin::BaseController
  def index
    authorize JobSchedule
    @schedules = JobSchedule::JOBS.keys.map { |key| JobSchedule.for(key) }
  end

  def run_now
    authorize JobSchedule
    schedule = JobSchedule.for(params[:id])
    runner = ManualJobRun.new(schedule)
    error = runner.enqueue
    message = error ? { alert: error } : { notice: "#{schedule.definition.fetch(:title)} queued for a one-time run." }
    redirect_to admin_jobs_path(anchor: schedule.key), status: :see_other, **message
  end

  def update
    authorize JobSchedule
    attributes = params.require(:job_schedule).permit(:enabled, :interval).to_h
    unless %w[0 1].include?(attributes[:enabled]) && JobSchedule::INTERVALS.key?(attributes[:interval])
      return head :unprocessable_entity
    end

    schedule = RecurringJobScheduler.sync(params[:id], attributes)
    redirect_to admin_jobs_path(anchor: schedule.key), status: :see_other,
      notice: "#{schedule.definition.fetch(:title)} schedule saved."
  end
end
