require "test_helper"

class CampsiteCancellationsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  class Sessions
    attr_reader :created, :expired, :session, :options
    attr_accessor :methods_offered, :url, :expiration_fails

    def initialize
      @created = []
      @expired = []
      @methods_offered = [ "card" ]
      @url = "https://checkout.stripe.com/c/pay/example"
    end

    def create(params, options)
      @options = options
      @created << params
      @session = Stripe::Checkout::Session.construct_from(
        id: "cs_#{created.size}", mode: "payment", status: "open", payment_status: "unpaid", url: url,
        metadata: params.fetch(:metadata), allowed_payment_method_types: methods_offered, currency: "usd",
        amount_total: params.fetch(:line_items).first.fetch(:price_data).fetch(:unit_amount)
      )
    end

    def retrieve(id)
      raise "Wrong session" if id != session.id
      session
    end

    def expire(id)
      raise Stripe::APIConnectionError, "timeout" if expiration_fails

      @expired << id
      session.status = "expired"
      session
    end

    def complete
      session.status = "complete"
      session.payment_status = "paid"
      session[:payment_intent] = "pi_returned"
    end
  end

  setup do
    travel_to Time.utc(2026, 6, 10, 19)
    @trip = trips(:yosemite)
    @site = campsites(:yosemite_a)
    @other = campsites(:yosemite_b)
    @admin = assign_role(users(:sam), :finance_admin)
    @other.update!(registered_by: users(:alex), registration_fee_cents: 5100)
    @site.update!(registration_fee_cents: 8500)
    @attempt = @site.create_campsite_reimbursement!.attempts.create!(
      source: "manual", method: "check", manual_sender: @admin, recipient: users(:alex),
      trip_name: @trip.name, site_label: @site.site_number, amount_cents: 8425, completed_at: 2.months.ago, status: "succeeded")
    @original_sessions = Rails.application.config.x.campsite_checkout_sessions
    Rails.application.config.x.campsite_checkout_sessions = @sessions = Sessions.new
    @original_secret = ENV["STRIPE_WEBHOOK_SECRET"]
    ENV["STRIPE_WEBHOOK_SECRET"] = "whsec_fixture"
  end

  teardown do
    Rails.application.config.x.campsite_checkout_sessions = @original_sessions
    ENV["STRIPE_WEBHOOK_SECRET"] = @original_secret
  end

  test "Pacific midnight closes new requests including stale submissions but leaves follow-up and repayment open" do
    log_in_as(@admin)
    campgrounds(:hidden_valley).update!(recreation_gov: true)
    travel_to Time.utc(2026, 6, 12, 6, 59, 59)
    path = admin_campsite_cancellations_path(trip_id: @trip.id)
    get path
    assert_select "#trip_id option[value=?]", @trip.id.to_s
    version = css_select("input[name='versions[#{@other.id}]']").sole["value"]
    prepare_record
    pay("72.48")
    travel_to Time.utc(2026, 6, 12, 7)
    get admin_campsite_cancellations_path(view: "trip")
    assert_select "#trip_id option[value=?]", @trip.id.to_s, count: 0
    assert_select "#trip_id option[value=?]", trips(:jtree).id.to_s
    get admin_campsite_cancellations_path
    assert_select "h2", text: "Outstanding (1)"
    get path
    assert_select ".cancellation-request", count: 0
    assert_select "button", text: "Resend link"
    get admin_trip_path(@trip)
    assert_select "a[href=?]", path, count: 0
    assert_no_enqueued_emails do
      post admin_campsite_cancellations_path, params: { trip_id: @trip.id, campsite_ids: [ @other.id ], versions: { @other.id => version } }
      assert_redirected_to path
      assert_match(/starting after today/, flash[:alert])
      travel_to Time.utc(2026, 6, 20, 12)
      request_sites(@other)
      assert_not @other.reload.cancellation_requested?
    end
    assert_enqueued_emails 1 do
      post resend_admin_campsite_cancellation_path(@record, trip_id: @trip.id)
    end
    @sessions.complete
    get @path
    assert_response :success
    assert_equal 7248, @record.reload.returned_cents
    get path
    assert_select "h2", text: "Settled (1)"
    assert_select ".cancellation-request", count: 0
  end

  test "winter cutoff uses PST and finance can close a prior report with no future trips" do
    winter = campsites(:jtree_a)
    winter.campground.update!(recreation_gov: true)
    winter.update!(registered_by: users(:alex), registration_fee_cents: 5000, registration_reimbursed_at: 1.day.ago,
      registration_reimbursed_by: @admin, registration_reimbursement_method: "check", registration_reimbursement_recorded_by: @admin)
    travel_to Time.utc(2026, 12, 4, 7, 59, 59)
    log_in_as(@admin)
    get admin_campsite_cancellations_path(view: "trip")
    assert_select "#trip_id option[value=?]", winter.trip_id.to_s
    assert_select "#trip_id option[value=?]", @trip.id.to_s, count: 0
    record = CampsiteCancellation.request!(winter.trip, [ winter.id.to_s ], @admin,
      versions: { winter.id.to_s => winter.cancellation_version })
    travel_to Time.utc(2026, 12, 4, 8)
    assert_not TripPolicy.new(@admin, winter.trip).request_campsite_cancellations?
    patch campsite_cancellation_path(token: record.generate_token_for(:holder)), params: { intent: "no_refund" }
    get admin_campsite_cancellations_path
    assert_select ".cancellation-filter, .cancellation-request", count: 0
    assert_select "button", text: "Accept no refund"
    patch review_admin_campsite_cancellation_path(record, trip_id: winter.trip_id)
    assert record.reload.reviewed_at?
  end

  test "site admins can request one site and resend without access to financial decisions or accounts" do
    @admin.roles = [ roles(:super_admin) ]
    users(:alex).create_payout_destination!(wallet: "venmo", identifier: "private-test-wallet", confirmed_at: Time.current)
    log_in_as(@admin)
    get admin_trip_path(@trip)
    path = admin_campsite_cancellations_path(trip_id: @trip.id)
    assert_select "a[href=?]", path, text: "Campsite cancellations"
    get path
    assert_response :success
    assert_select "input[name='campsite_ids[]']:not([disabled])", count: 2
    assert_select ".cancellation-request legend", text: /Trip:\s*Yosemite Valley Spring/ do
      assert_select "a[href=?]", admin_trip_path(@trip), text: @trip.name
      assert_select ".cancellation-trip-dates", text: "06/12/26 – 06/15/26"
      assert_select ".cancellation-trip-location", text: @trip.location
    end
    assert_select ".cancellation-site-summary", text: /Campsite #{@site.site_number}\s*Reservation holder:/m do
      assert_select ".cancellation-reservation-holder", text: "Reservation holder: Alex Rivera"
      assert_select "strong", count: 1, text: @site.campground.name
    end
    assert_select "template#review-site-#{@site.id} strong", text: "#{@site.campground.name}:"
    assert_select "a[href=?]", admin_campsite_reimbursements_path, count: 0
    assert_not_includes response.body, "private-test-wallet"
    assert_not_includes response.body, "$84.25"
    assert_emails 1 do
      request_sites(@site)
      assert_redirected_to path
    end
    assert_includes ActionMailer::Base.deliveries.last.text_part.decoded, "$74.25"
    assert_not @other.reload.cancellation_requested?
    record = @site.reload.campsite_cancellation
    assert_equal @admin, record.requested_by
    assert_enqueued_emails 1 do
      post resend_admin_campsite_cancellation_path(record, trip_id: @trip.id)
    end
    CampsiteRepayment.new(record).confirm!(no_refund: true)
    get path
    assert_select "tr##{ActionView::RecordIdentifier.dom_id(record)}", text: /No refund · needs review/
    assert_select ".cancellation-table .admin-record-title" do
      assert_select "a[href=?]", admin_trip_path(@trip, anchor: "admin-campsite-#{@site.id}"), text: @site.campground.name
      assert_select "a + .cancellation-site-number", text: "Campsite #{@site.site_number}"
      assert_select "div", text: "06/12/26 – 06/15/26", count: 0
    end
    assert_select "button", text: "Accept no refund", count: 0
    assert_select "td[data-label='Returned']", count: 0
    assert_not_includes response.body, "private-test-wallet"
    assert_not_includes response.body, "$74.25"
    patch review_admin_campsite_cancellation_path(record, trip_id: @trip.id), as: :json
    assert_response :forbidden
    assert_raises(Pundit::NotAuthorizedError) { record.review!(@admin) }
    assert_not record.reload.settled?
    get admin_campsite_reimbursements_path, as: :json
    assert_response :forbidden
    assert_not TripPolicy.new(@admin, @trip).reimburse_campsites?
    @admin.roles = [ roles(:platform_admin) ]
    get path
    assert_select "button", text: "Accept no refund"
    assert_select ".admin-nav [aria-current]", count: 1, text: "Cancellations"
    patch review_admin_campsite_cancellation_path(record, trip_id: @trip.id)
    assert record.reload.settled?
  end

  test "Trips menu has one entry per authorized destination in order" do
    log_in_as(@admin)
    {
      super_admin: [ "Trips", "Trip Reports", "Campsite Review", "Cancellations" ],
      platform_admin: [ "Trips", "Trip Reports", "Campsite Review", "Cancellations" ],
      finance_admin: [ "Trips", "Cancellations" ],
      trip_admin: [ "Trips", "Trip Reports", "Campsite Review" ]
    }.each do |slug, labels|
      @admin.roles = [ roles(slug) ]
      get admin_trips_path
      assert_response :success
      assert_equal labels, css_select(".admin-nav > details:first-child a").map(&:text)
      labels.each { |label| assert_select ".admin-nav a", text: label, count: 1 }
      get admin_campsite_cancellations_path
      if slug == :trip_admin
        assert_redirected_to root_path
      else
        assert_select ".admin-nav [aria-current]", count: 1, text: "Cancellations"
      end
    end
    @admin.roles = [ roles(:technical_admin) ]
    get admin_jobs_path
    assert_select ".admin-nav summary", text: "Trips", count: 0
    @admin.roles = []
    @trip.update!(campsite_coordinator: @admin)
    get admin_trips_path
    assert_equal [ "Trips", "Trip Reports" ], css_select(".admin-nav > details:first-child a").map(&:text)
    @admin.roles = [ roles(:finance_admin) ]
    get admin_trips_path
    assert_equal [ "Trips", "Trip Reports", "Campsite Review", "Cancellations" ], css_select(".admin-nav > details:first-child a").map(&:text)
  end

  test "coordinators, members, technical and trip admins cannot access cancellation endpoints directly" do
    prepare_record
    log_in_as(@admin)
    [ nil, :technical_admin, :trip_admin, :coordinator ].each do |role|
      @admin.roles = role && role != :coordinator ? [ roles(role) ] : []
      @trip.update!(campsite_coordinator: @admin) if role == :coordinator
      get admin_campsite_cancellations_path, as: :json
      assert_response :forbidden
      assert_no_enqueued_emails do
        request_sites(@other)
        assert_redirected_to root_path
        post resend_admin_campsite_cancellation_path(@record, trip_id: @trip.id), as: :json
        assert_response :forbidden
      end
      assert_raises(Pundit::NotAuthorizedError) do
        CampsiteCancellation.request!(@trip, [ @other.id.to_s ], @admin, versions: { @other.id.to_s => @other.cancellation_version })
      end
      assert_not @other.reload.cancellation_requested?
    end
  end

  test "only marked campgrounds are offered and reclassification blocks a stale batch but preserves follow-up" do
    log_in_as(@admin)
    @other.update!(campground: campgrounds(:hidden_valley))
    get admin_campsite_cancellations_path(view: "trip")
    assert_select "#trip_id option[value=?]", @trip.id.to_s
    assert_select "#trip_id option[value=?]", trips(:jtree).id.to_s, count: 0
    get admin_campsite_cancellations_path(trip_id: @trip.id)
    assert_select "#cancel-site-#{@site.id}"
    assert_select "#cancel-site-#{@other.id}", count: 0
    assert_no_enqueued_emails do
      assert_no_difference "CampsiteCancellation.count" do
        request_sites(@other)
        assert_match(/Recreation.gov/, flash[:alert])
      end
    end
    prepare_record
    @site.campground.update!(recreation_gov: false)
    get admin_trip_path(@trip)
    assert_select "a[href=?]", admin_campsite_cancellations_path(trip_id: @trip.id), count: 0
    get admin_campsite_cancellations_path(trip_id: @trip.id)
    assert_select ".cancellation-request", count: 0
    assert_select "button", text: "Resend link"
    get @path
    assert_response :success
    assert_select "input[name=amount]"
  end

  test "an occupied site rejects the entire stale selection including guests and minors" do
    log_in_as(@admin)
    versions = { @site.id.to_s => @site.cancellation_version }
    signup = create_campsite_signup!(campsite: @site, user: @admin, status: "pending_payment")
    guest = create_campsite_signup!(campsite: @site, user: users(:alex), guest_of_signup: signup, guest_position: 1)
    [ 5, 15 ].each do |age|
      signup.campsite_signup_minors.create!(first_name: "Kid", last_name: "Climber", relationship: "child", age: age)
    end
    assert_equal 4, @site.reload.active_participant_count
    get admin_campsite_cancellations_path(trip_id: @trip.id)
    assert_select "#cancel-site-#{@site.id}[disabled][aria-describedby]"
    assert_select ".cancellation-site", text: /\$84.25.*4 participants/m
    assert_select "#cancel-site-#{@other.id}:not([disabled])"
    assert_no_enqueued_emails do
      assert_no_difference "CampsiteCancellation.count" do
        post admin_campsite_cancellations_path, params: { trip_id: @trip.id, campsite_ids: versions.keys, versions: versions }
        assert_match(/4 participants/, flash[:alert])
        signup.update!(status: "canceled")
        assert_equal 1, @site.reload.active_participant_count
        request_sites(@site)
        assert_match(/1 participant/, flash[:alert])
      end
    end
    assert guest.reload.confirmed?
    assert @attempt.reload.succeeded?
    assert_equal 0, CampsiteSignupPaymentRefund.count
  end

  test "a stale booking cannot use a campsite closed by another request" do
    stale_site = Campsite.find(@site.id)
    assert_not stale_site.cancellation_requested?
    prepare_record
    signup = stale_site.campsite_signups.build(user: @admin, arrival_date: stale_site.arrival_date, checkout_date: stale_site.checkout_date)
    assert_not signup.save
    assert_includes signup.errors[:campsite], "is closed for cancellation"
  end

  test "missing, repeated and multiple campsite selections cannot create or send a request" do
    log_in_as(@admin)
    assert_no_enqueued_emails do
      assert_no_difference "CampsiteCancellation.count" do
        [ [], [ @site, @site ], [ @site, @other ] ].each do |sites|
          request_sites(*sites)
          assert_match(/exactly one campsite/, flash[:alert])
          versions = sites.to_h { |site| [ site.id.to_s, site.cancellation_version ] }
          assert_raises(CampsiteCancellation::Unavailable) do
            CampsiteCancellation.request!(@trip, sites.map { |site| site.id.to_s }, @admin, versions: versions)
          end
        end
      end
    end
  end

  test "finance requests sites separately, sends one private email each, preserves payouts and participants" do
    log_in_as(@admin)
    signup = create_campsite_signup!(campsite: @site, user: @admin, status: "canceled")
    get admin_campsite_cancellations_path(trip_id: @trip.id)
    assert_response :success
    assert_select "input[type=radio][name='campsite_ids[]'][required]:not([checked])", count: 2
    assert_emails(1) { request_sites(@site) }
    assert_emails(1) { request_sites(@other) }
    assert_equal 2, CampsiteCancellation.count
    assert_no_enqueued_emails { request_sites(@site) }
    assert signup.reload.canceled?
    assert_equal @site, signup.campsite
    assert_equal 0, CampsiteSignupPaymentRefund.count
    assert_equal 0, @site.reload.available_participant_capacity
    assert_equal 0, @trip.reload.available_participant_capacity
    assert @site.registration_reimbursed?
    assert @attempt.reload.succeeded?
    assert_equal @attempt, @site.campsite_cancellation.reimbursement_attempt
    assert_not @site.destroy
    assert_not @site.update(registered_by: @admin)
    assert @trip.reload.published?
    emails = ActionMailer::Base.deliveries.last(2)
    reservations_url = "https://www.recreation.gov/account/reservations"
    emails.each do |mail|
      assert_equal "Cragmont Campsite Cancellation Request", mail.subject
      assert_includes mail.text_part.decoded, reservations_url
      assert_includes mail.html_part.decoded, %Q(href="#{reservations_url}">Recreation.gov</a>)
    end
    paid = emails.detect { |mail| mail.text_part.decoded.include?(@site.site_number) }
    assert_equal [ users(:alex).email ], paid.to
    [ paid.text_part, paid.html_part ].each do |part|
      body = part.decoded
      assert_includes body, "Recreation.gov"
      deadline = (@site.arrival_date - 2).strftime("%B %-d, %Y")
      assert_includes body, "please cancel by #{deadline}, which is 48 hours before your scheduled arrival."
      assert_includes body, "$84.25"
      assert_includes body, "$74.25"
      assert_equal 1, body.scan("/campsite_cancellation?token=").size
      assert_not_includes body, @other.site_number
    end
    unpaid = (emails - [ paid ]).first
    assert_includes unpaid.text_part.decoded, "No repayment is due"
    get URI(paid.text_part.decoded[%r{https?://\S+/campsite_cancellation\?token=\S+}]).request_uri
    assert_select "a[href=?]", reservations_url, text: "Recreation.gov"
    assert_select ".campsite-return strong", text: "by #{(@site.arrival_date - 2).strftime("%B %-d, %Y")},"
    assert_includes response.body, "48 hours before your scheduled arrival"
    assert_select ".campsite-return strong", text: "#{@site.campground.name}: Campsite #{@site.site_number}"
    assert_select ".campsite-return span", text: "Arrival: #{@site.arrival_date.to_fs(:long)}"
    assert_select ".campsite-return span", text: "Checkout: #{@site.checkout_date.to_fs(:long)}"
    assert_select "input[name='amount'][value='74.25'][required]"
    assert_nil @site.campsite_cancellation.reload.confirmed_at
    get admin_campsite_cancellations_path
    assert_select "h2", text: "Outstanding (2)"
    get admin_trip_path(@trip)
    assert_response :success
    assert_select "#admin-campsite-#{@site.id}", text: /Awaiting cancellation/
  end

  test "unprivileged coordinator, wrong trip, missing holder and in-flight payout cannot initiate" do
    request_sites(@site)
    assert_redirected_to new_session_path
    users(:alex).roles = [ roles(:trip_admin) ]
    log_in_as(users(:alex))
    request_sites(@site)
    assert_redirected_to root_path
    log_in_as(@admin)
    assert_no_enqueued_emails do
      request_sites(campsites(:jtree_a))
      @other.update!(registered_by: nil)
      request_sites(@other)
      @other.update!(registered_by: users(:alex))
      @attempt.update!(status: "processing")
      request_sites(@site)
    end
    assert_empty CampsiteCancellation.all
    @attempt.update!(status: "succeeded", recipient: @admin)
    request_sites(@site)
    assert_empty CampsiteCancellation.all
  end

  test "unreimbursed reservation accepts confirmation only, rejects payments, bookings and stale reimbursement" do
    version = @other.manual_reimbursement_version
    prepare_record(@other)
    get @path
    assert_select "input[name='amount']", count: 0
    pay("41.00")
    assert_empty @sessions.created
    patch @path, params: { intent: "confirm" }
    assert @record.reload.settled?
    assert_not @other.reload.reimbursable_registration?
    assert_nil @other.manual_reimbursement_version
    assert_raises(CampsiteReimbursementPayment::Unavailable) do
      CampsiteReimbursementPayment.new(@other, @admin).record_manual!(sender_id: @admin.id, method: "other",
        date: Date.current.iso8601, notes: nil, reference: nil, version: version)
    end
    log_in_as(@admin)
    post trip_campsite_campsite_signup_path(@trip, @other), params: waiver_signature_params
    assert_redirected_to trip_path(@trip)
    post admin_trip_campsite_signups_path(@trip), params: { campsite_signup: { campsite_id: @other.id, user_id: users(:alex).id } }
    assert_empty @trip.campsite_signups
    get admin_campsite_reimbursements_path
    assert_select "#campsite-reimbursement-#{@other.id}", count: 0
    assert_equal 6, @trip.reload.available_participant_capacity
  end

  test "a stale selection cannot email a different holder and a linked request cannot pay after cancellation" do
    log_in_as(@admin)
    version = @other.cancellation_version
    @other.update!(registered_by: @admin)
    assert_no_enqueued_emails do
      post admin_campsite_cancellations_path, params: { trip_id: @trip.id, campsite_ids: [ @other.id ],
        versions: { @other.id.to_s => version } }
    end
    assert_empty CampsiteCancellation.all
    @other.update!(registered_by: users(:alex))
    submission = users(:alex).reimbursement_requests.create!(campsite: @other, campground: @other.campground,
      registration_number: "RES-013", receipts: [ { io: File.open(Rails.root.join("public/icon.png")), filename: "reservation.png" } ],
      campsite_number: @other.site_number, fees_paid: "51.00", arrival_date: @other.arrival_date, checkout_date: @other.checkout_date)
    submission.update!(field_confirmations: submission.review_fields.index_with { @admin.id })
    assert submission.manual_reimbursement_available?
    request_sites(@other)
    assert_not submission.reload.manual_reimbursement_available?
    get edit_admin_reimbursement_request_path(submission)
    assert_response :success
    assert_select ".request-manual-reimbursement", count: 0
    assert_includes response.body, "Awaiting cancellation"
    assert_enqueued_emails 1 do
      post resend_admin_campsite_cancellation_path(@other.reload.campsite_cancellation, trip_id: @trip.id)
    end
    assert_equal 1, CampsiteCancellation.count
    assert submission.reload.pending?
    cancellation = @other.campsite_cancellation
    path = campsite_cancellation_path(token: cancellation.generate_token_for(:holder))
    patch path, params: { intent: "confirm" }
    assert cancellation.reload.settled?
    assert submission.reload.denied?
    assert_equal "The campsite has been canceled.", submission.denial_reason
    assert_nil submission.denied_by_id
    assert_equal Time.current, submission.denied_at
    assert_not_includes ReimbursementRequest.finance_pending, submission
    get edit_admin_reimbursement_request_path(submission)
    assert_select "dd", text: "System"
    log_in_as(users(:alex))
    post reimbursements_path, params: { reimbursement_request: { request_type: "cancellation_fee",
      campsite_cancellation_id: cancellation.id, fees_paid: "10.00" } }
    fee = cancellation.reload.fee_request
    assert fee.pending?
    denied_at = submission.denied_at
    travel 1.hour
    patch path, params: { intent: "confirm" }
    assert_equal denied_at, submission.reload.denied_at
    assert fee.reload.pending?
  end

  test "a public participant and an assigned coordinator cannot book, reopen or fill from the waitlist" do
    prepare_record
    user = users(:alex)
    log_in_as(user)
    signup = create_waitlisted_signup!(trip: @trip, user: user, waitlist_eligible_at: Time.current)
    assert_not_includes @trip.reload.waitlist_confirmation_campsites_for(signup), @site
    post trip_campsite_campsite_signup_path(@trip, @site), params: waiver_signature_params
    assert signup.reload.waitlisted?
    patch move_to_campsite_admin_trip_campsite_signup_path(@trip, signup),
      params: { campsite_signup: { campsite_id: @site.id } }
    assert signup.reload.waitlisted?
    patch enable_direct_signups_admin_trip_campsite_path(@trip, @site)
    assert_not @site.reload.direct_signup_available?
    get trip_path(@trip)
    assert_response :success
    assert_select "#campsite-#{@site.id} form", count: 0
    assert_select "#campsite-#{@site.id}", text: /Awaiting cancellation/
  end

  test "tokens are purpose-bound, expire and do not expose details to crawlers or analytics" do
    prepare_record
    get @path
    assert_response :success
    assert_equal "strict-origin", response.headers["Referrer-Policy"]
    assert_includes response.headers["Cache-Control"], "no-store"
    assert_includes response.headers["X-Robots-Tag"], "noindex"
    get campsite_cancellation_path(token: @record.signed_id(purpose: :trip_payment_request))
    assert_response :not_found
    travel 91.days do
      get @path
      assert_response :not_found
      assert_not_includes response.body, @site.site_number
    end
  end

  test "legacy paid fee floors estimate at zero and no refund stays open until finance reviews" do
    @other.update!(registration_fee_cents: 825, registration_reimbursed_at: 1.month.ago, registration_reimbursed_by: @admin,
      registration_reimbursement_method: "check", registration_reimbursement_recorded_by: @admin)
    prepare_record(@other)
    assert_equal 0, @record.estimated_cents
    patch @path, params: { intent: "no_refund" }
    assert @record.reload.no_refund_reported_at?
    assert_not @record.settled?
    assert_nil @record.paid_at
    review = review_admin_campsite_cancellation_path(@record, trip_id: @trip.id)
    patch review
    assert_not @record.reload.settled?
    log_in_as(@admin)
    get admin_campsite_cancellations_path
    assert_select "button", text: "Accept no refund"
    patch review
    assert @record.reload.settled?
    assert_equal @admin, @record.reviewed_by
    pay("8.00")
    assert_empty @sessions.created
  end

  test "only exact positive card amounts up to reimbursement and a card-only session are accepted" do
    prepare_record
    [ "", "0", "-10", ".499", "0.49", "1.001", "1e1", "84.26", "NaN", "7425" ].each do |value|
      pay(value)
      assert_response :unprocessable_entity
    end
    assert_empty @sessions.created
    @sessions.methods_offered = %w[card link]
    pay("74.25")
    assert_response :service_unavailable
    @sessions.methods_offered = [ "card" ]
    @sessions.url = "https://checkout.stripe.com.bad.example/pay"
    pay("74.25")
    assert_response :service_unavailable
    assert_nil @record.reload.stripe_session_id
  end

  test "only selected admins receive the first confirmation and never the holder link" do
    prepare_record
    ReimbursementSubscription.finance.create!(user: @admin)
    ReimbursementSubscription.campsite_cancellation.create!(user: @admin)
    assert_emails 1 do
      2.times { patch @path, params: { intent: "confirm" } }
    end
    email = ActionMailer::Base.deliveries.last
    assert_equal [ @admin.email ], email.to
    [ email.text_part, email.html_part ].each do |part|
      assert_includes part.decoded, @record.label
      assert_includes part.decoded, admin_campsite_cancellations_path(trip_id: @trip.id)
      assert_not_includes part.decoded, "token="
    end
    assert_no_enqueued_emails { pay("74.25") }
    log_in_as(@admin)
    get admin_campsite_cancellations_path
    assert_select "td[data-label=Status] .status.warning-status.awaiting-repayment", text: /Canceled\s+Awaiting repayment/ do
      assert_select "br", count: 1
    end
  end

  test "checkout confirmation respects unsubscribing before delivery" do
    prepare_record
    subscription = ReimbursementSubscription.campsite_cancellation.create!(user: @admin)
    assert_enqueued_emails 1 do
      pay("74.25")
    end
    subscription.destroy!
    assert_no_emails { deliver_enqueued_emails }
  end

  test "unreimbursed sites get up to three cancellation reminders" do
    travel_to Time.utc(2026, 5, 1, 19)
    prepare_record(@other)
    3.times do |index|
      travel 7.days
      assert_emails(1) { perform_enqueued_jobs only: CampsiteCancellationReminderJob, at: Time.current }
      assert_equal index + 1, @record.reload.cancellation_reminders_sent
      assert_no_emails { CampsiteCancellationReminderJob.perform_now(@record.id, index) }
    end
    assert_no_enqueued_jobs only: CampsiteCancellationReminderJob
    email = ActionMailer::Base.deliveries.last
    assert_includes email.subject, "cancellation reminder"
    assert_includes email.text_part.decoded, CampsiteCancellation::RESERVATIONS_URL
    assert_includes email.html_part.decoded, "Confirm cancellation"
  end

  test "weekly reminders switch stages and display independent counts" do
    travel_to Time.utc(2026, 5, 1, 19)
    prepare_record
    travel 7.days
    assert_emails(1) { perform_enqueued_jobs only: CampsiteCancellationReminderJob, at: Time.current }
    patch @path, params: { intent: "confirm" }
    travel 7.days
    assert_no_emails { perform_enqueued_jobs only: CampsiteCancellationReminderJob, at: Time.current }
    assert_emails(1) { perform_enqueued_jobs only: CampsiteRepaymentReminderJob, at: Time.current }
    log_in_as(@admin)
    get admin_campsite_cancellations_path
    assert_select ".cancellation-details p", text: "Cancellation: 1 of 3"
    assert_select ".cancellation-details p", text: "Repayment: 1 of 3"
  end

  test "automatic cancellation reminders stop on arrival or on admin request" do
    travel_to Time.utc(2026, 5, 1, 19)
    prepare_record
    @record.stop_reminders!
    travel 7.days
    assert_no_emails { perform_enqueued_jobs only: CampsiteCancellationReminderJob, at: Time.current }
    patch @path, params: { intent: "confirm" }
    assert_no_enqueued_jobs only: CampsiteRepaymentReminderJob
    prepare_record(@other)
    travel_to Time.utc(2026, 6, 12, 19)
    assert_no_emails { perform_enqueued_jobs only: CampsiteCancellationReminderJob, at: Time.current }
  end

  test "three weekly emails maximum even with duplicate jobs" do
    prepare_record
    patch @path, params: { intent: "confirm" }
    3.times do |index|
      travel 7.days
      assert_emails(1) { perform_enqueued_jobs only: CampsiteRepaymentReminderJob, at: Time.current }
      assert_no_emails { CampsiteRepaymentReminderJob.perform_now(@record.id, index) }
      assert_equal index + 1, @record.reload.reminders_sent
    end
    assert_no_enqueued_jobs only: CampsiteRepaymentReminderJob
    assert_not @record.settled?
  end

  test "admins can stop a pending reminder without closing the balance or disabling manual resend" do
    prepare_record
    patch @path, params: { intent: "confirm" }
    url = stop_reminders_admin_campsite_cancellation_path(@record, trip_id: @trip.id)
    log_in_as_member
    patch url, as: :json
    assert_response :forbidden
    assert_nil @record.reload.reminders_stopped_at
    log_in_as(@admin)
    get admin_campsite_cancellations_path
    assert_select "button", text: "Stop reminders"
    patch url
    assert_response :see_other
    assert @record.reload.reminders_stopped_at?
    assert @record.awaiting_repayment?
    travel 7.days
    assert_no_emails { perform_enqueued_jobs only: CampsiteRepaymentReminderJob, at: Time.current }
    assert_no_enqueued_jobs only: CampsiteRepaymentReminderJob
    assert_enqueued_emails 1 do
      post resend_admin_campsite_cancellation_path(@record, trip_id: @trip.id)
    end
  end

  test "confirmation starts one weekly reminder sequence until a no-refund report" do
    prepare_record
    assert_enqueued_with(job: CampsiteRepaymentReminderJob, args: [ @record.id ], at: 7.days.from_now) do
      patch @path, params: { intent: "confirm" }
    end
    assert_no_enqueued_jobs only: CampsiteRepaymentReminderJob do
      patch @path, params: { intent: "confirm" }
    end
    get @path
    assert_response :success
    assert_not_includes response.body, "48 hours before your scheduled arrival"
    assert_select "summary.button", text: "I’ve received the refund"
    assert_includes response.body, "repay Cragmont by card"
    assert_not_includes response.body, "Have you already canceled"
    2.times do |index|
      travel 7.days
      assert_enqueued_with(job: CampsiteRepaymentReminderJob, args: [ @record.id, index + 1 ], at: 7.days.from_now) do
        assert_emails 1 do
          perform_enqueued_jobs only: CampsiteRepaymentReminderJob, at: Time.current
        end
      end
    end
    email = ActionMailer::Base.deliveries.last
    assert_equal [ @record.holder.email ], email.to
    [ email.text_part, email.html_part ].each do |part|
      assert_includes part.decoded, "Return your refund"
      assert_includes part.decoded, @record.label
    end
    patch @path, params: { intent: "no_refund" }
    travel 7.days
    assert_no_emails { perform_enqueued_jobs only: CampsiteRepaymentReminderJob, at: Time.current }
    assert_no_enqueued_jobs only: CampsiteRepaymentReminderJob
  end

  test "checkout schedules a reminder but completed payment suppresses it even without webhook" do
    prepare_record
    assert_enqueued_jobs 1, only: CampsiteRepaymentReminderJob do
      pay("73.19")
    end
    @sessions.complete
    travel 7.days
    assert_no_emails { perform_enqueued_jobs only: CampsiteRepaymentReminderJob, at: Time.current }
    assert_no_enqueued_jobs only: CampsiteRepaymentReminderJob
    assert @record.reload.paid_at?
  end

  test "abandoned sessions resume, must expire before editing and can be replaced after expiration" do
    prepare_record
    patch @path, params: { intent: "confirm" }
    assert @record.reload.confirmed_at?
    assert_not @record.settled?
    2.times { pay("73.19") }
    assert_redirected_to @sessions.url
    assert_equal 1, @sessions.created.size
    assert_equal [ "card" ], @sessions.created.first[:allowed_payment_method_types]
    assert_not_includes @sessions.created.first[:success_url], "token"
    assert @sessions.options[:idempotency_key].present?
    assert_equal 7319, @record.reload.checkout_cents
    @sessions.expiration_fails = true
    pay("76.10")
    assert_response :service_unavailable
    assert_equal 1, @sessions.created.size
    @sessions.expiration_fails = false
    pay("76.10")
    assert_equal [ "cs_1" ], @sessions.expired
    assert_equal 7610, @record.reload.checkout_cents
    @sessions.session.status = "expired"
    pay("76.10")
    assert_equal "cs_3", @record.reload.stripe_session_id
    patch @path, params: { intent: "no_refund" }
    assert_equal [ "cs_1", "cs_3" ], @sessions.expired
    assert @record.reload.no_refund_reported_at?
  end

  test "late webhook and stale no-refund form never replace a paid checkout" do
    prepare_record
    pay("65.18")
    first_session_id = @record.reload.stripe_session_id
    pay("70.10")
    @sessions.complete
    CampsiteRepayment.new(@record).verify!(first_session_id)
    assert_nil @record.reload.paid_at
    patch @path, params: { intent: "no_refund" }
    assert_nil @record.reload.no_refund_reported_at
    assert_equal 7010, @record.returned_cents
    assert_equal 2, @sessions.created.size
  end

  test "success return and signed webhook settle verified cents only once as a cost offset" do
    prepare_record
    pay("73.19")
    get @path, params: { stripe_checkout: "success" }
    assert_nil @record.reload.paid_at
    @sessions.complete
    webhook(signed: false)
    assert_response :bad_request
    assert_nil @record.reload.paid_at
    webhook
    assert_response :success
    paid = @record.reload.paid_at
    assert paid
    assert_equal 7319, @record.returned_cents
    assert_equal(-106, @record.variance_cents)
    assert_equal "pi_returned", @record.stripe_payment_intent_id
    webhook
    get @path
    assert_select "h1.page-title-with-icon span", text: "Repayment received"
    assert_select "h1 svg[aria-hidden=true]", count: 1
    assert_includes response.body, "$73.19"
    pay("74.25")
    assert_equal 1, @sessions.created.size
    assert_equal paid, @record.reload.paid_at
    summary = TripRevenueSummary.call(@trip)
    assert_equal 0, summary.total_revenue_cents
    assert_equal 0, summary.one_time_payment_requests_cents
    assert_equal 7319, summary.campsite_recovery_cents
    assert_equal 5100 + 8425 - 7319, summary.total_expense_cents
    log_in_as(@admin)
    get admin_campsite_cancellations_path
    assert_select "h2", text: "Settled (1)"
    history = css_select(".cancellation-details ol").first.text.squish
    assert_includes history, "Cancellation confirmed by #{@record.holder.full_name}"
    assert_includes history, "Repayment received from #{@record.holder.full_name}"
    assert_includes response.body, "-$1.06"
    get admin_trip_path(@trip)
    assert_includes response.body, "+$73.19"
    assert_select "#admin-campsite-#{@site.id} .campsite-fee-summary p", text: /Repaid to Cragmont:\s+\$73\.19/
  end

  test "server rejects mismatches even with signed events and recovers via return without webhook" do
    prepare_record
    pay("80.05")
    @sessions.complete
    { amount_total: 7425, mode: "setup", status: "open", currency: "eur", payment_status: "unpaid",
      payment_intent: nil, metadata: { "campsite_cancellation_id" => "99999" }, allowed_payment_method_types: [ "paypal" ] }.each do |key, wrong|
      original = @sessions.session[key]
      @sessions.session[key] = wrong
      webhook
      assert_response :service_unavailable
      assert_nil @record.reload.paid_at
      @sessions.session[key] = original
    end
    get @sessions.created.first[:success_url]
    assert_equal 8005, @record.reload.returned_cents
    assert_equal 580, @record.variance_cents
  end

  test "holder opens paid cancellation without a token, confirms, and sees only remaining work" do
    prepare_record
    signed_path = my_campsite_cancellation_path(@site)
    log_in_as users(:alex)
    original = @record.attributes
    assert_no_enqueued_jobs do
      get my_campsites_path(campsite_filter: "not_reimbursed")
      assert_response :success
      assert_select ".profile-campsite-filters a[aria-current]", /Not reimbursed\s*1/
      assert_select "#payment_campsite_#{@site.id}", count: 0
      assert_select ".campsite-task", count: 1 do
        assert_select ".status:first-child", "Cancellation requested"
        assert_select "a[href=?]", CampsiteCancellation::RESERVATIONS_URL, text: "Recreation.gov"
        assert_select "a[href=?][data-turbo-frame=_top]", signed_path, text: "Please cancel this campsite"
        assert_select "p", /June 10, 2026/
        assert_select "p", /\$84.25.*\$74.25/
      end
      refute_includes response.body, "campsite_cancellation?token"
      get my_campsites_path(campsite_filter: "all")
      assert_select ".campsite-task a[href=?]", signed_path, text: "Please cancel this campsite"
      assert_select "#payment_campsite_#{@site.id} .profile-campsite-club" do
        assert_select ".campsite-paid", "Paid"
        assert_select "a[href=?]", signed_path, text: "Please cancel this campsite"
      end
      get signed_path
      assert_response :success
      assert_select ".campsite-return form[action=?]", signed_path
      refute_includes response.body, "campsite_cancellation?token"
      assert_equal original, @record.reload.attributes
    end
    patch signed_path, params: { intent: "confirm" }
    assert_redirected_to signed_path
    assert @record.reload.confirmed_at?
    get my_campsites_path
    assert_select ".campsite-task a[href=?]", signed_path, text: "Return refund or report no refund"
    assert_select ".campsite-task > .status:first-child", "Refund needed"
    get my_campsites_path(campsite_filter: "cancellations")
    assert_select ".profile-campsite-club a[href=?]", signed_path, text: "Return refund or report no refund"
    assert_select ".profile-campsite", /Canceled/
    assert_select ".campsite-task a[href=?]", signed_path, text: "Return refund or report no refund"
    refute_includes response.body, "Please cancel this campsite"
    patch signed_path, params: { intent: "no_refund" }
    assert_redirected_to signed_path
    get my_campsites_path(campsite_filter: "all")
    assert_select ".campsite-tasks", count: 0
    assert_select ".campsite-cancellation-status", /Waiting for Finance review/
    assert_select ".campsite-cancellation-status a[href=?]", signed_path
    @record.reload.review!(@admin)
    get my_campsites_path(campsite_filter: "reimbursed")
    assert_select ".profile-campsite, .campsite-tasks", count: 0
    get my_campsites_path(campsite_filter: "cancellations")
    assert_select ".campsite-tasks, .campsite-cancellation-status a", count: 0
    assert_select ".campsite-cancellation-status", /Review complete/
  end

  test "member links enforce login and holder and ignore injected email tokens on both verbs" do
    prepare_record
    signed_path = my_campsite_cancellation_path(@site)
    get signed_path
    assert_redirected_to new_session_path(return_to: signed_path)
    log_in_as @admin
    assert_no_enqueued_jobs do
      get my_campsites_path
      assert_select ".campsite-tasks", count: 0
      token = @record.generate_token_for(:holder)
      get signed_path, params: { token: token }
      assert_response :not_found
      refute_includes response.body, @site.site_number
      patch signed_path, params: { intent: "confirm", token: token }
      assert_response :not_found
      @site.update_column(:registered_by_id, @admin.id)
      get signed_path
      assert_response :not_found
      get my_campsites_path(campsite_filter: "all")
      assert_select ".campsite-tasks, .campsite-cancellation-status", count: 0
      get my_campsites_path(campsite_filter: "cancellations")
      assert_select ".campsite-details, .campsite-number, .campsite-cancellation-status", count: 0
      log_in_as users(:alex)
      patch signed_path, params: { intent: "confirm" }
      assert_response :not_found
      assert_nil @record.reload.confirmed_at
    end
  end

  test "signed in checkout status changes only after explicit verification" do
    prepare_record
    log_in_as users(:alex)
    signed_path = my_campsite_cancellation_path(@site)
    patch signed_path, params: { intent: "pay", amount: "73.19" }
    assert_redirected_to @sessions.url
    refute_includes @sessions.created.sole[:success_url], "token"
    @sessions.complete
    assert_no_enqueued_jobs do
      get my_campsites_path
      assert_select ".campsite-task a[href=?]", signed_path, text: "Review card payment"
      assert_select ".campsite-task > .status:first-child", "Check payment status"
      get signed_path
      assert_select "button", "Check payment status"
      assert_nil @record.reload.paid_at
      patch signed_path, params: { intent: "verify" }
      assert_redirected_to signed_path
      assert @record.reload.paid_at?
      get my_campsites_path(campsite_filter: "all")
      assert_select ".campsite-tasks", count: 0
      assert_select ".campsite-cancellation-status", /Repaid \$73.19/
      assert_equal 1, @sessions.created.size
    end
  end

  test "cancellations have their own count and pages through settlement regardless of the original payment" do
    prepare_record(@other)
    prepare_record(@site)
    @record.update!(confirmed_at: Time.current)
    paid = @site.dup
    paid.update!(site_number: "P1", car_capacity: 0, registration_reimbursed_at: Date.current,
      registration_reimbursement_method: "other", registration_reimbursed_by: @admin, registration_reimbursement_recorded_by: @admin)
    unpaid = @other.dup
    unpaid.update!(site_number: "U1", car_capacity: 0)
    9.times do |i|
      closed = @other.dup
      closed.update!(site_number: "C#{i}", car_capacity: 0)
      CampsiteCancellation.insert!({ campsite_id: closed.id, holder_id: users(:alex).id, requested_by_id: @admin.id,
        confirmed_at: Time.current, reimbursed_cents: 0, estimated_cents: 0 })
    end
    log_in_as users(:alex)
    get my_campsites_path
    assert_select ".profile-campsite-filters a[aria-current]", /All\s*13/
    assert_select ".profile-campsite", count: 10
    assert_equal [ "All 13", "Not reimbursed 1", "Reimbursed 1", "Cancellations 11" ],
      css_select(".profile-campsite-filters a").map { |link| link.text.squish }
    attention = css_select(".campsite-tasks").sole.to_html
    get my_campsites_path(campsite_filter: "not_reimbursed")
    assert_select ".profile-campsite", count: 1
    assert_select "#payment_campsite_#{unpaid.id}"
    assert_select ".campsite-tasks[aria-labelledby=campsite-tasks-heading] h2#campsite-tasks-heading", "Campsites requiring attention"
    assert_select ".campsite-task", count: 2
    assert_select ".campsite-task .status", count: 2
    assert_equal attention, css_select(".campsite-tasks").sole.to_html
    get my_campsites_path(campsite_filter: "reimbursed")
    assert_equal attention, css_select(".campsite-tasks").sole.to_html
    assert_select ".profile-campsite", count: 1
    assert_select "#payment_campsite_#{paid.id}"
    get my_campsites_path(campsite_filter: "cancellations")
    assert_select ".profile-campsite", count: 10
    assert_equal attention, css_select(".campsite-tasks").sole.to_html
    first = css_select(".profile-campsite").map { |row| row["id"] }
    next_page = css_select(".profile-campsite-pages a").sole["href"]
    get next_page
    assert_select ".profile-campsite-filters a[aria-current]", /Cancellations/
    assert_select ".profile-campsite", count: 1
    assert_equal attention, css_select(".campsite-tasks").sole.to_html
    assert_equal 11, (first + css_select(".profile-campsite").map { |row| row["id"] }).uniq.length
    get my_campsites_path(campsite_filter: "all", campsite_page: 2)
    assert_select ".profile-campsite", count: 3
    assert_equal attention, css_select(".campsite-tasks").sole.to_html
  end

  test "unpaid cancellation survives pagination then offers a fee claim without prompting for a repayment" do
    prepare_record(@other)
    log_in_as users(:alex)
    UserCampsiteHistory::PER_PAGE.times do |i|
      @other.dup.update!(site_number: "R#{i}", car_capacity: 0)
    end
    signed_path = my_campsite_cancellation_path(@other)
    get my_campsites_path
    assert_select ".profile-campsite", count: 10
    assert_select "#payment_campsite_#{@other.id}", count: 0
    assert_select ".campsite-task p", /No repayment is due/
    assert_select ".campsite-task a[href=?]", signed_path
    get my_campsites_path(campsite_filter: "reimbursed")
    assert_select ".campsite-task a[href=?]", signed_path
    patch signed_path, params: { intent: "confirm" }
    assert_redirected_to signed_path
    get my_campsites_path(campsite_filter: "all", campsite_page: 2)
    assert_select ".campsite-tasks", count: 0
    assert_select ".campsite-cancellation-status a[href=?]",
      new_reimbursement_path(request_type: "cancellation_fee", campsite_cancellation_id: @record.id)
    claim = users(:alex).reimbursement_requests.create!(campsite_cancellation: @record.reload, request_type: "club_expense",
      expense_date: Date.current, description: "Fee", fees_paid: "10")
    get my_campsites_path(campsite_filter: "all", campsite_page: 2)
    assert_select ".campsite-cancellation-status a[href=?]", reimbursement_path(claim), text: /Pending/
    assert_select ".campsite-tasks", count: 0
  end

  test "a reversed provider payment suppresses refund prompts and shows review instead" do
    prepare_record
    @attempt.update_columns(status: "returned")
    log_in_as users(:alex)
    get my_campsites_path(campsite_filter: "cancellations")
    assert_select ".campsite-task", count: 0
    assert_select ".campsite-cancellation-status", /Finance needs to review/
    assert_select ".campsite-cancellation-status a[href=?]", new_help_request_path
  end

  private

  def request_sites(*sites)
    post admin_campsite_cancellations_path, params: { trip_id: @trip.id, campsite_ids: sites.map(&:id),
      versions: sites.to_h { |site| [ site.id.to_s, site.reload.cancellation_version ] } }
  end

  def prepare_record(site = @site)
    @record = CampsiteCancellation.request!(@trip, [ site.id.to_s ], @admin, versions: { site.id.to_s => site.reload.cancellation_version })
    @path = campsite_cancellation_path(token: @record.generate_token_for(:holder))
  end

  def pay(amount)
    patch @path, params: { intent: "pay", amount: amount }
  end

  def webhook(signed: true)
    payload = { id: "evt_return", object: "event", type: "checkout.session.completed",
      data: { object: { id: @record.reload.stripe_session_id, object: "checkout.session",
        metadata: { campsite_cancellation_id: @record.id.to_s } } } }.to_json
    timestamp = Time.current.to_i
    signature = OpenSSL::HMAC.hexdigest("SHA256", "whsec_fixture", "#{timestamp}.#{payload}")
    post stripe_webhooks_path, params: payload, headers: { "CONTENT_TYPE" => "application/json",
      "Stripe-Signature" => signed ? "t=#{timestamp},v1=#{signature}" : "invalid" }
  end
end
