module ReimbursementsHelper
  def member_reimbursement_account(destination)
    identifier = destination.display_identifier
    if destination.recipient_type == "PHONE" && PayoutDestination::US_PHONE.match?(identifier)
      identifier = number_to_phone(identifier.delete("^0-9").last(10), area_code: true)
    end
    safe_join([ tag.strong("#{PayoutDestination::WALLETS.fetch(destination.wallet)}:"), identifier ], " ")
  end

  def reimbursement_recorder(subject, attempt: subject.reimbursement_attempt)
    if attempt
      name = attempt.initiator_name.presence || attempt.initiated_by&.full_name
      return [ "PayPal (automatic)", ("initiated by #{name}" if name) ].compact.join(" · ") if attempt.automated?
    elsif subject.is_a?(Campsite)
      name = subject.registration_reimbursement_recorded_by&.full_name
    end
    name.presence || "Unknown"
  end

  def reimbursement_senders
    @reimbursement_senders ||= User.with_admin_role.preload(:roles).sort_by do |sender|
      priority = if sender.finance_admin?
        0
      elsif sender.platform_admin?
        1
      else
        2
      end
      [ priority, sender.full_name.downcase, sender.id ]
    end
  end

  def reimbursement_sender_label(sender)
    "#{sender.full_name} #{reimbursement_admin_roles(sender)}"
  end

  def reimbursement_admin_roles(admin)
    slugs = %w[finance_admin platform_admin] | Role::SLUGS
    names = (slugs & admin.role_slugs).map { |slug| Role::NAMES.fetch(slug) }
    "(#{names.join(", ")})"
  end

  def reimbursement_edit_title(submission)
    submission.club_expense? ? "Edit club expense" : "Edit campsite reimbursement"
  end

  def reimbursement_history_date(date)
    date.strftime("%-m/%-d/%y")
  end

  def reimbursement_decimal_amount(submission)
    amount = submission.is_a?(Campsite) ? submission.registration_fee : submission.fees_paid
    number_with_precision(amount, precision: 2, delimiter: "", separator: ".")
  end

  def venmo_prefill_available?(destination)
    destination.wallet == "venmo" && destination.recipient_type == "USER_HANDLE" &&
      PayoutDestination::VENMO_HANDLE.match?(destination.identifier_for_payout)
  end

  def payment_link_note(submission, destination)
    return unless destination.paypal_me? || venmo_prefill_available?(destination)

    return "Cragmont – Club expense – #{submission.expense_date.strftime("%-m/%-d/%Y")}" if submission.is_a?(ReimbursementRequest) && submission.club_expense?

    campsite_payment_description(submission)
  end

  def reimbursement_description(submission)
    return campsite_payment_description(submission) if submission.campsite_registration?
    return campsite_payment_description(submission.canceled_campsite, cancellation: true) if submission.campsite_cancellation_id?

    "Cragmont Climbing: #{submission.description.sub(/\ACragmont Climbing:\s*/i, "")}"
  end

  def campsite_payment_description(submission, cancellation: false)
    site = submission.is_a?(Campsite) ? submission : submission.campsite || submission
    number = reimbursement_site_identifier(site.site_number)
    location = site.campground.name.squish
    location = "#{location} campsite #{number}" if number
    location = "Campsite cancellation fee – #{location}" if cancellation
    arrival = venmo_campsite_date(site.arrival_date, year: site.arrival_date.year != site.checkout_date.year)
    checkout = venmo_campsite_date(site.checkout_date, year: true)
    "Cragmont Climbing: #{location} / #{arrival} - #{checkout}"
  end

  def reimbursement_campsite_label(number)
    identifier = reimbursement_site_identifier(number)
    "Campsite ##{identifier}" if identifier
  end

  def receipt_pdf_link(label, path, button: false, show_type: true)
    text = show_type ? "#{label} (PDF)" : label
    options = { target: "_blank", rel: "noopener noreferrer", data: { turbo: false },
      aria: { label: "#{label} (PDF), opens in a new tab" } }
    button ? ui_link(text, path, variant: :secondary, **options) : link_to(text, path, **options)
  end

  private

  def reimbursement_site_identifier(number)
    number.to_s.strip.sub(/\A(?:campsite\b\s*|#\s*)+/i, "").presence
  end

  def venmo_campsite_date(date, year:)
    day = "#{date.strftime("%B")} #{date.day.ordinalize}"
    year ? "#{day}, #{date.year}" : day
  end
end
