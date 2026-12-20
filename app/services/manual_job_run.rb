class ManualJobRun
  def initialize(schedule, cache: Rails.cache)
    @schedule = schedule
    @cache = cache
  end

  def unavailable_reason
    block = @schedule.provider_block
    return block if block

    case @schedule.key
    when "sync_club_calendar"
      "Calendar sync is unavailable in this environment." unless ClubCalendarSync.configured?
    when JobSchedule::CHECKOUT
      "PayPal checkout configuration is incomplete." unless PaymentProvider.paypal_enabled?
    when JobSchedule::PAYOUTS
      "PayPal payout configuration is incomplete." unless PaypalPayoutsClient.sending_enabled?
    end
  end

  def enqueue
    reason = unavailable_reason
    return reason if reason

    key = "admin/jobs/run-now/#{@schedule.key}"
    unless @cache.write(key, true, expires_in: 30.seconds, unless_exist: true)
      return "A run was requested recently. Wait 30 seconds before trying again."
    end

    # Resolve only the server-defined job class, never a value from the request.
    job = @schedule.definition.fetch(:class).constantize
    queued = @schedule.key == JobSchedule::PAYOUTS ? job.perform_later(manual: true) : job.perform_later
    return if queued && queued.successfully_enqueued?

    @cache.delete(key)
    "This job could not be queued. Check its settings and try again."
  rescue SolidQueue::Job::EnqueueError, ActiveJob::EnqueueError
    @cache.delete(key)
    "The queue is unavailable. Try again later."
  end
end
