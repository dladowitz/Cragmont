if Rails.env.production? || Rails.env.staging?
  SolidQueue.on_scheduler_start do
    Rails.application.executor.wrap { RecurringJobScheduler.sync_all }
  end
end
