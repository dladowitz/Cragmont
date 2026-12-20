class QueueCleanupJob < ApplicationJob
  queue_as :solid_queue_recurring

  def perform
    SolidQueue::Job.clear_finished_in_batches(sleep_between_batches: 0.3)
  end
end
