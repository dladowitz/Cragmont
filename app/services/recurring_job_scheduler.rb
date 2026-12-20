class RecurringJobScheduler
  def self.sync_all
    JobSchedule::JOBS.each_key { |key| sync(key) }
  end

  def self.sync(key, attributes = {})
    definition = JobSchedule::JOBS.fetch(key) { raise ActiveRecord::RecordNotFound }
    schedule = JobSchedule.find_or_create_by!(key: key) { |row| row.interval = definition.fetch(:interval) }
    schedule.with_lock do
      schedule.update!(attributes) if attributes.any?
      next if Rails.env.development?

      desired = schedule.task_options
      SolidQueue::RecurringTask.transaction do
        current = SolidQueue::RecurringTask.where(key: [ key, "#{key}_offset" ]).index_by(&:key)
        # Solid Queue detects dynamic schedule changes by record ID. Replace changed
        # rows atomically, keeping stable keys for its per-run duplicate protection.
        current.each do |name, task|
          options = desired[name]
          if options && !task.static? && task.schedule == options[:schedule] &&
              task.class_name == options[:class] && task.command == options[:command]
            desired.delete(name)
          else
            task.destroy!
          end
        end
        desired.each { |name, options| SolidQueue.schedule_recurring_task(name, **options) }
      end
    end
    schedule
  end
end
