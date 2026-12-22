class JobSchedule < ApplicationRecord
  CHECKOUT = "reconcile_paypal_checkout"
  PAYOUTS = "reconcile_paypal_payouts"
  JOBS = {
    "sync_club_calendar" => {
      title: "Club calendar sync", interval: "5m", class: "ClubCalendarSyncJob",
      description: "Updates trip events on Google Calendar. Pausing leaves new trips and schedule changes off the calendar."
    },
    "refresh_album_covers" => {
      title: "Album cover refresh", interval: "24h", class: "AlbumCoverRefreshJob",
      description: "Refreshes cover photos for public trip reports. Pausing can leave outdated or missing covers."
    },
    CHECKOUT => {
      title: "PayPal checkout reconciliation", interval: "150s", class: "PaypalCheckoutReconciliationJob",
      description: "Checks pending orders and refunds. Pausing can leave spots on hold and refunds unresolved."
    },
    PAYOUTS => {
      title: "PayPal payout reconciliation", interval: "15m", class: "PaypalPayoutReconciliationJob",
      description: "Follows up on pending reimbursements and retries unsent notices. Pausing can delay payout updates and notifications."
    },
    "check_database_storage" => {
      title: "Database storage alerts", interval: "1h", class: "DatabaseStorageCheckJob",
      description: "Checks the Memory / Storage limit. Above 75%, each Site Admin gets at most one email per Pacific calendar day. Pausing stops automatic checks. Run now can send alerts."
    },
    "clear_solid_queue_finished_jobs" => {
      title: "Queue cleanup", interval: "1h", class: "QueueCleanupJob",
      description: "Removes old completed jobs from Solid Queue. Pausing lets queue records build up in the database."
    }
  }.freeze

  # Each option divides a day evenly, so intervals stay consistent across midnight.
  INTERVALS = {
    "1m" => "1 minute", "2m" => "2 minutes", "150s" => "2½ minutes", "5m" => "5 minutes",
    "10m" => "10 minutes", "15m" => "15 minutes", "20m" => "20 minutes", "30m" => "30 minutes",
    "1h" => "1 hour", "2h" => "2 hours", "3h" => "3 hours", "4h" => "4 hours",
    "6h" => "6 hours", "8h" => "8 hours", "12h" => "12 hours", "24h" => "24 hours"
  }.freeze

  validates :key, inclusion: { in: JOBS.keys }
  validates :interval, inclusion: { in: INTERVALS.keys }
  validates :enabled, inclusion: { in: [ true, false ] }

  def self.for(key)
    raise ActiveRecord::RecordNotFound unless JOBS.key?(key)

    find_or_initialize_by(key: key) { |row| row.interval = JOBS.fetch(key).fetch(:interval) }
  end

  def definition
    JOBS.fetch(key)
  end

  def interval_label
    INTERVALS.fetch(interval)
  end

  def default_label
    return "Daily at 8:00 PM PST or 9:00 PM PDT" if key == "refresh_album_covers"
    return "Hourly at minute 12" if key == "clear_solid_queue_finished_jobs"

    "Every #{INTERVALS.fetch(definition.fetch(:interval))}"
  end

  def environment_block
    case key
    when CHECKOUT
      "PayPal checkout is disabled in this environment." unless PaymentProvider.paypal_checkout_flag_enabled?
    when PAYOUTS
      "Automated PayPal payouts are disabled in this environment." unless PaypalPayoutsClient.payouts_flag_enabled?
    end
  end

  def provider_block
    return environment_block if environment_block
    return unless key == CHECKOUT && !PaymentProvider.paypal_selection

    "PayPal is neither the club default nor selected for any user."
  end

  def task_options
    return {} unless enabled?
    return {} if environment_block

    schedules.each_with_index.to_h do |cron, index|
      task_key = index.zero? ? key : "#{key}_offset"
      [ task_key, definition.slice(:class).merge(schedule: cron) ]
    end
  end

  private

  def schedules
    return [ "0 */5 * * * *", "30 2-59/5 * * * *" ] if interval == "150s"
    return [ "0 4 * * *" ] if key == "refresh_album_covers" && interval == "24h"
    return [ "*/#{interval.to_i} * * * *" ] if interval.end_with?("m")

    minute = key == "clear_solid_queue_finished_jobs" ? 12 : 0
    hours = interval == "24h" ? "0" : "*/#{interval.to_i}"
    [ "#{minute} #{hours} * * *" ]
  end
end
