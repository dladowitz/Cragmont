require "commonmarker"

module ApplicationHelper
  include UiHelper
  TRIP_DETAILS_EMAIL_MARKDOWN_TAGS = %w[p h1 h2 h3 h4 ul ol li strong em a br hr].freeze
  TRIP_DETAILS_EMAIL_MARKDOWN_ATTRIBUTES = %w[href title target rel].freeze

  def membership_badge(user)
    user.member? ? ui_badge("Member", tone: :success) : ui_badge("Non-member", tone: :warning)
  end

  def required_marker
    safe_join([
      tag.span("*", class: "required-marker", aria: { hidden: "true" }),
      tag.span("required", class: "visually-hidden")
    ], " ")
  end

  def required_label(form, method, text = nil, options = {})
    form.label(method, nil, options) do
      safe_join([ text || method.to_s.humanize, required_marker ], " ")
    end
  end

  def required_label_tag(name, text = nil, options = {})
    label_tag(name, nil, options) do
      safe_join([ text || name.to_s.humanize, required_marker ], " ")
    end
  end

  def visible_environment_name
    return unless Rails.env.development? || Rails.env.staging?

    Rails.env.to_s.titleize
  end

  def google_analytics_measurement_id
    return unless Rails.env.production?

    ENV["GOOGLE_ANALYTICS_MEASUREMENT_ID"].presence
  end

  def render_resource_article(resource, body: resource.body, editor: nil)
    return if body.blank?

    images = ResourceImages.new(resource, editor, body).available
    render_content_page_markdown(body, rel: Resource::LINK_REL, images: images)
  end

  def render_content_page_markdown(markdown, rel: "noopener", images: {}, source_positions: false)
    html = Commonmarker.to_html(markdown.to_s, options: { extension: { header_ids: nil }, render: { sourcepos: source_positions } })
    tags = %w[p h2 h3 h4 ul ol li strong em a br]
    attributes = %w[href title target rel]
    attributes << "data-sourcepos" if source_positions
    if images.any?
      fragment = Nokogiri::HTML5.fragment(html)
      fragment.css("img").each do |image|
        blob = images[image["src"]]
        if blob
          image["src"] = rails_blob_path(blob, disposition: "inline")
        else
          image.remove
        end
      end
      html = fragment.to_html
      tags << "img"
      attributes.concat(%w[src alt])
    end
    sanitized_html = sanitize(html, tags: tags, attributes: attributes)

    public_member_content(add_external_link_attributes(sanitized_html, rel: rel))
  end

  def member_links_login_path
    new_session_path(return_to: request.path)
  end

  def formatted_trip_end_time(trip)
    return if trip.end_time.blank?

    time = trip.end_time.strftime("%-l:%M%P")
    trip.meeting_time.present? && trip.end_time <= trip.meeting_time ? "#{time} (next day)" : time
  end

  def member_link_to(text, url, **options)
    return link_to(text, url, **options) if current_user.present?

    link_to("#{public_member_text(text)} (log in to reveal)", member_links_login_path, **options.except(:target, :rel))
  end

  def public_external_link_to(text, url, **options)
    return member_link_to(text, url, **options) if member_link_privacy.private_url?(url)

    link_to(public_member_text(text), url, **options)
  end

  def public_member_text(text, trip: @trip)
    return text if respond_to?(:current_user) && current_user.present?

    member_link_privacy(trip).redact_text(text)
  end

  def member_link_privacy(trip = @trip)
    MemberLinkPrivacy.new(urls: [ trip&.whatsapp_group, trip&.photo_album_url ])
  end

  def public_member_content(html)
    return html if respond_to?(:current_user) && current_user.present?

    member_link_privacy.redact_html(html, login_path: member_links_login_path).html_safe
  end

  def render_trip_details_email_markdown(markdown)
    html = Commonmarker.to_html(markdown.to_s, options: { extension: { header_ids: nil } })

    sanitize_trip_details_email_html(html)
  end

  def linkified_simple_format(text)
    public_member_content(simple_format(linkify_urls(text), {}, sanitize: false))
  end

  def linkify_urls(text)
    source = text.to_s
    parts = []
    cursor = 0
    url_pattern = %r{https?://[^\s<]+}

    source.to_enum(:scan, url_pattern).each do
      match = Regexp.last_match
      parts << ERB::Util.html_escape(source[cursor...match.begin(0)])

      url_text = match[0]
      trailing_punctuation = url_text[/[.,!?;:)\]]+\z/].to_s
      link_text = trailing_punctuation.present? ? url_text.delete_suffix(trailing_punctuation) : url_text
      safe_url = safe_external_url(link_text)

      if safe_url.present?
        parts << link_to(link_text, safe_url, target: "_blank", rel: "noopener")
        parts << ERB::Util.html_escape(trailing_punctuation)
      else
        parts << ERB::Util.html_escape(url_text)
      end

      cursor = match.end(0)
    end

    parts << ERB::Util.html_escape(source[cursor..])
    safe_join(parts)
  end

  def sanitize_trip_details_email_html(html)
    sanitized_html = sanitize(
      html.to_s,
      tags: TRIP_DETAILS_EMAIL_MARKDOWN_TAGS,
      attributes: TRIP_DETAILS_EMAIL_MARKDOWN_ATTRIBUTES
    )

    add_external_link_attributes(sanitized_html)
  end

  def help_request_status_class(status)
    case status
    when "replied"
      "replied-status"
    when "resolved"
      "resolved-status"
    else
      "open-status"
    end
  end

  def help_request_status_pill(help_request)
    ui_badge(help_request.status.titleize, pill: true, class: help_request_status_class(help_request.status))
  end

  def format_cents(cents)
    number_to_currency(BigDecimal(cents.to_i.to_s) / 100)
  end

  def format_trip_cost(cents)
    return "Free" if cents.to_i.zero?

    format_cents(cents)
  end

  def format_class_price(price)
    value = price.to_s.strip
    return if value.blank?
    return value if value.start_with?("$")

    "$#{value}"
  end

  def trip_type_badge(trip, icon: nil)
    label = public_trip_type_label(trip)
    ui_badge(icon ? safe_join([ icon, label ]) : label, class: [ "trip-type-badge", public_trip_type_badge_class(trip) ])
  end

  def public_trip_type_label(trip)
    trip.class_trip? ? "External Class" : trip.trip_type_label
  end

  def public_trip_type_badge_class(trip)
    if trip.class_trip?
      "external-class-badge"
    elsif trip.gym_outing?
      "gym-outing-badge"
    elsif trip.uses_day_trip_signups?
      "day-trip-badge"
    end
  end

  def stripe_dashboard_payment_url(payment_intent_id)
    return if payment_intent_id.blank? || ENV["STRIPE_ACCOUNT_ID"].blank?

    account_path = ENV.fetch("STRIPE_ACCOUNT_ID")
    environment_path = Rails.env.production? ? nil : "test"

    [ "https://dashboard.stripe.com", account_path, environment_path, "payments", payment_intent_id ].compact.join("/")
  end

  def safe_external_url(url)
    uri = URI.parse(url.to_s)
    return unless uri.is_a?(URI::HTTP) && uri.host.present?

    uri.to_s
  rescue URI::InvalidURIError
    nil
  end

  def no_cancellation_refund_message(payment)
    if payment&.refunded?
      "This payment has already been fully refunded."
    elsif payment&.refundable? && payment.remaining_refundable_amount_cents.zero?
      "A refund is already pending for the remaining balance."
    elsif payment&.refundable?
      "You won’t receive a refund. The refund deadline has passed."
    elsif payment&.waived?
      "No refund is due because your campsite fee was waived."
    else
      "No refund is due because no payment was collected."
    end
  end

  def payment_fee_breakdown(payment)
    PaymentFeeBreakdown.new(payment).line_items
  end

  def payment_fee_table_rows(payment)
    PaymentFeeBreakdown.new(payment).table_rows
  end

  def show_letter_opener_link?
    Rails.env.development? || (Rails.env.staging? && respond_to?(:current_user) && current_user&.site_admin_access?)
  end

  def letter_opener_path
    "/admin/letter_opener"
  end

  def letter_opener_label
    count = letter_opener_message_count

    count.nil? ? "Letter Opener" : "Letter Opener (#{count})"
  end

  def letter_opener_message_count
    return unless show_letter_opener_link?

    letters_location = letter_opener_letters_location
    return 0 unless letters_location.directory?

    Dir.children(letters_location).count do |entry|
      letters_location.join(entry).directory?
    end
  rescue SystemCallError
    nil
  end

  def letter_opener_letters_location
    if defined?(LetterOpenerWeb) && LetterOpenerWeb.respond_to?(:config)
      LetterOpenerWeb.config.letters_location
    else
      Rails.root.join("tmp", "letter_opener")
    end
  end

  def add_external_link_attributes(html, rel: "noopener")
    fragment = Nokogiri::HTML5.fragment(html)
    fragment.css("a[href]").each do |link|
      next unless link["href"].match?(%r{\Ahttps?://}i)

      link["target"] = "_blank"
      link["rel"] = rel
    end

    fragment.to_html.html_safe
  end

  class PaymentFeeBreakdown
    def initialize(payment)
      @payment = payment
      @signup = payment.campsite_signup
      @snapshot = payment.pricing_snapshot.presence || {}
    end

    def line_items
      items = adult_line_items + minor_line_items
      fee = snapshot["processing_fee_cents"].to_i
      items << { label: "Processing fee", details: [ { label: "Processing fee", amount_cents: fee } ] } if fee.positive?
      items
    end

    def table_rows
      line_items.map do |line_item|
        first_two_nights = line_item[:details].find { |detail| detail[:label] == "First 2 nights" }
        additional_nights = line_item[:details].find { |detail| detail[:label].start_with?("Additional ") }
        total_cents = line_item[:details].sum { |detail| detail.fetch(:amount_cents, 0).to_i }

        {
          label: line_item[:label],
          first_two_nights: amount_text(first_two_nights),
          additional_nights: amount_text(additional_nights),
          total_cents: total_cents
        }
      end
    end

    private

    attr_reader :payment, :signup, :snapshot

    def adult_line_items
      (0...adult_count).map do |index|
        {
          label: adult_label(index),
          details: priced_details(first_two_nights_fee_cents, extra_night_fee_cents)
        }
      end
    end

    def minor_line_items
      minor_ages.each_with_index.map do |age, index|
        {
          label: minor_label(index, age),
          details: age < uncounted_minor_age_limit ? free_minor_details : priced_details(minor_fee_cents, minor_extra_night_fee_cents)
        }
      end
    end

    def adult_label(index)
      return signup.user.full_name if index.zero?

      adult_guests[index - 1]&.user&.full_name || "Adult #{index + 1}"
    end

    def minor_label(index, age)
      minor = minors[index]
      return "#{minor.first_name} #{minor.last_name}".strip if minor.present?

      "Minor #{index + 1} (age #{age})"
    end

    def adult_guests
      @adult_guests ||= signup.guest_signups.includes(:user).order(:guest_position, :created_at).to_a
    end

    def minors
      @minors ||= signup.campsite_signup_minors.order(:id).to_a
    end

    def priced_details(first_two_nights_cents, extra_night_cents)
      details = [ { label: "First 2 nights", amount_cents: first_two_nights_cents } ]
      if extra_night_count.positive?
        details << {
          label: additional_night_label(extra_night_count, extra_night_cents),
          amount_cents: extra_night_count * extra_night_cents
        }
      end
      details
    end

    def free_minor_details
      details = [ { label: "First 2 nights", amount_text: "Free" } ]
      if extra_night_count.positive?
        details << { label: additional_night_label(extra_night_count, 0), amount_text: "Free" }
      end
      details
    end

    def additional_night_label(count, fee_cents)
      "Additional #{'night'.pluralize(count)} (#{count} x #{ApplicationController.helpers.format_cents(fee_cents)})"
    end

    def amount_text(detail)
      return "None" if detail.blank?

      detail[:amount_text] || ApplicationController.helpers.format_cents(detail[:amount_cents])
    end

    def adult_count
      snapshot.fetch("adult_count", 1 + signup.guest_signups.size).to_i
    end

    def minor_ages
      ages = minors.map { |minor| minor.age.to_i }
      expected_count = snapshot.fetch("counted_minor_count", 0).to_i + snapshot.fetch("free_minor_count", 0).to_i

      return ages if expected_count.zero? || ages.size >= expected_count

      ages + Array.new(expected_count - ages.size, uncounted_minor_age_limit)
    end

    def extra_night_count
      snapshot.fetch("extra_night_count") { [ night_count - 2, 0 ].max }.to_i
    end

    def night_count
      snapshot.fetch("night_count", signup.night_count).to_i
    end

    def first_two_nights_fee_cents
      snapshot.fetch("first_two_nights_fee_cents", signup.trip.first_two_nights_fee_cents).to_i
    end

    def extra_night_fee_cents
      snapshot.fetch("extra_night_fee_cents", signup.trip.extra_night_fee_cents).to_i
    end

    def minor_fee_cents
      snapshot.fetch("minor_fee_cents", signup.trip.minor_fee_cents).to_i
    end

    def minor_extra_night_fee_cents
      snapshot.fetch("minor_extra_night_fee_cents", signup.trip.minor_extra_night_fee_cents).to_i
    end

    def uncounted_minor_age_limit
      snapshot.fetch("uncounted_minor_age_limit", signup.trip.uncounted_minor_age_limit).to_i
    end
  end
end
