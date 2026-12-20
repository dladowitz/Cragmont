module Admin::JobsHelper
  PAYPAL_SWITCHES = {
    JobSchedule::CHECKOUT => "PAYPAL_CHECKOUT_ENABLED",
    JobSchedule::PAYOUTS => "PAYPAL_PAYOUTS_ENABLED"
  }.freeze

  def paypal_switch_status(schedule)
    name = PAYPAL_SWITCHES.fetch(schedule.key)
    return name unless current_user.site_admin_access?

    state = case ENV[name]
    when "true" then "true"
    when "false" then "false"
    when nil then "unset"
    else "invalid"
    end
    "#{name}=#{state}"
  end

  def automatic_job_status(schedule, blocked)
    status = if !schedule.enabled?
      "Paused in Jobs."
    elsif blocked
      "Automatic runs paused."
    else
      "Automatic schedule enabled every #{schedule.interval_label}."
    end

    if schedule.key == JobSchedule::CHECKOUT
      selection = case PaymentProvider.paypal_selection
      when :club then "PayPal is the club default."
      when :individual then "PayPal is selected for individual users."
      else "PayPal is neither the club default nor selected for any user."
      end
    end
    [ status, schedule.environment_block, selection ].compact.join(" ")
  end
end
