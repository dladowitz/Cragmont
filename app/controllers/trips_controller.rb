class TripsController < ApplicationController
  ARCHIVED_TRIPS_PER_PAGE = 5

  before_action :set_trip, only: %i[show waiver]
  # Campsites, open spots, and who signed up are members-only, and none of it gets indexed.
  before_action :require_trip_login, only: %i[past_trips show waiver]

  def index
    # Signed-out visitors see what's planned, not what's open.
    response.set_header("X-Robots-Tag", "noindex")
    @trips = Trip.published_for_public.includes(:campsite_coordinator, :partner_company, :class_signups, campsites: :campsite_cancellation)
  end

  def public_past_trips
    response.set_header("X-Robots-Tag", "noindex")
    load_past_trips
    render :past_trips
  end

  def past_trips
    load_past_trips
  end

  def what_to_expect
    @content_page = ContentPage.current!("what_to_expect")
  end

  def day_trip_what_to_expect
    @content_page = ContentPage.current!("day_trip_what_to_expect")
    render :what_to_expect
  end

  def safety
    @content_page = ContentPage.current!("how_to_think_about_safety")
  end

  def waiver
    signing = WaiverSigning.new(user: current_user, trip: @trip)
    render json: {
      acknowledgement: render_to_string(partial: "shared/waiver_acknowledgement", formats: [ :html ], locals: { signing: signing, modal: true }),
      release: render_to_string(partial: "shared/waiver_section", formats: [ :html ], locals: { version: signing.version, section: :release }),
      current: current_user.current_waiver_for_year(signing.year).present?
    }
  end

  def show
    if @trip.uses_day_trip_signups?
      @day_trip_signups = @trip.day_trip_signups.confirmed.primary.includes(:user, :day_trip_signup_minors, guest_signups: :user).order(:created_at)
      @day_trip_waitlisted_signups = @trip.day_trip_signups.waitlisted.primary.includes(:user, :day_trip_signup_minors, guest_signups: :user).order(:created_at)
      @current_day_trip_signup = @trip.day_trip_signups.active.includes(:day_trip_signup_minors, guest_signups: :user).find_by(user: current_user) if user_signed_in?
      render :day_trip_show
    elsif @trip.class_trip?
      @class_signups = @trip.class_signups.confirmed.includes(:user).order(:created_at)
      @current_class_signup = @trip.class_signups.active.find_by(user: current_user) if user_signed_in?
      @class_reminder = ContentPage.current!("class_reminder")
      render :class_show
    else
      @campsites = @trip.campsites.includes(:campground, :campsite_cancellation, { parking_spots: { assigned_campsite_signup: :user } }, campsite_signups: [ :user, :campsite_signup_minors, { guest_of_signup: :user } ]).order(:arrival_date, :site_number)
      if @campsites.any? { |campsite| campsite.campground.location == "Yosemite National Park" }
        @campsite_check_in = ContentPage.current!("campsite_check_in")
      end
      @climbing_partner_requests = @trip.climbing_partner_requests.includes(:user).order(:created_at, :id)
      @current_climbing_partner_request = @trip.climbing_partner_requests.find_by(user: current_user) if user_signed_in?
      @current_signup = @trip.campsite_signups.active.includes(:campsite, :payments, { guest_of_signup: :user }, guest_signups: [ :user, :campsite ]).find_by(user: current_user) if user_signed_in?
      @waitlisted_signups = @trip.waitlisted_signups
      @waitlist_confirmation_campsites = @current_signup&.waitlisted? ? @trip.waitlist_confirmation_campsites_for(@current_signup) : []
      @waitlist_confirmation_campsite_ids = @waitlist_confirmation_campsites.map(&:id)
      @completion_signup = participant_details_signup || guest_details_signup
      return redirect_to_trip_login unless user_signed_in?
      @charge_processing_fee = SiteSetting.current.charge_processing_fee_for?(@completion_signup&.user || current_user)
      @confirmed_participant = @current_signup&.confirmed?
      @show_payment_success_modal = payment_success_return?
      if @show_payment_success_modal
        missing_waiver_signups = payment_success_missing_waiver_signups
        @payment_success_missing_waiver_links = payment_success_missing_waiver_links(missing_waiver_signups)
      end
    end
  end

  private

  def load_past_trips
    archived_trips_scope = Trip.archived_for_public
    archived_trips_scope = archived_trips_scope.includes(:campsite_coordinator, :partner_company, :class_signups, campsites: :campsite_cancellation) if user_signed_in?

    @archived_current_page = [ params[:archived_page].to_i, 1 ].max
    @total_archived_trips = archived_trips_scope.count
    @archived_total_pages = (@total_archived_trips.to_f / ARCHIVED_TRIPS_PER_PAGE).ceil
    @archived_total_pages = 1 if @archived_total_pages.zero?
    @archived_current_page = @archived_total_pages if @archived_current_page > @archived_total_pages

    @archived_trips = archived_trips_scope
      .offset((@archived_current_page - 1) * ARCHIVED_TRIPS_PER_PAGE)
      .limit(ARCHIVED_TRIPS_PER_PAGE)
  end

  def set_trip
    @trip = Trip.visible_for_public.find(params[:id])
  end

  def require_trip_login
    # Emailed completion links sign campsite participants in during show, which checks again.
    return if user_signed_in? || (action_name == "show" && params[:complete_signup].present? && !@trip.uses_day_trip_signups? && !@trip.class_trip?)

    redirect_to_trip_login
  end

  def redirect_to_trip_login
    redirect_to new_session_path(return_to: request.path), alert: "Tie in first: log in to see trips."
  end

  def participant_details_signup
    return if params[:complete_signup].blank?

    signup = CampsiteSignup.includes(:campsite).find_signed(params[:complete_signup], purpose: :complete_participant_details)
    return if signup.blank? || signup.user.deleted_at?
    return if signup.trip_id != @trip.id
    return if !signup.confirmed? || signup.campsite.blank?
    @participant_completion_token = params[:complete_signup]
    if signup.user.default_password?
      log_in_completion_signup(signup)
    elsif user_signed_in?
      return if signup.user_id != current_user.id
    else
      log_in_completion_signup(signup)
    end

    return if signup.arrival_date.present? && signup.checkout_date.present? && signup.waiver_signed?

    signup
  end

  def guest_details_signup
    return if params[:complete_signup].blank?

    signup = CampsiteSignup.includes(:campsite, :user).find_signed(params[:complete_signup], purpose: :complete_guest_details)
    return if signup.blank? || signup.user.deleted_at?
    return if signup.trip_id != @trip.id || signup.campsite.blank?
    return unless signup.guest?

    @guest_completion_token = params[:complete_signup]

    log_in_completion_signup(signup)
    return if signup.arrival_date.present? && signup.checkout_date.present? && signup.waiver_signed?

    signup
  end

  def log_in_completion_signup(signup)
    sign_in(signup.user)
    @current_signup = signup
  end

  def payment_success_return?
    @current_signup&.confirmed? && (params[:stripe_checkout] == "success" ||
      (params[:checkout] == "success" && @current_signup.current_payment&.paid?))
  end

  def payment_success_missing_waiver_signups
    return [] if @current_signup.blank? || @current_signup.guest?

    @current_signup.guest_signups.confirmed.includes(:user, :campsite).reject(&:waiver_signed?)
  end

  def payment_success_missing_waiver_links(signups)
    signups.map do |signup|
      {
        name: signup.user.full_name,
        waiver_path: guest_waiver_path(signup),
        waiver_url: guest_waiver_url(signup),
        email_path: trip_guest_waiver_email_path(@trip, signup)
      }
    end
  end

  def guest_waiver_path(signup)
    trip_path(@trip, complete_signup: signup.signed_id(purpose: :complete_guest_details), anchor: "campsite-#{signup.campsite_id}")
  end

  def guest_waiver_url(signup)
    trip_url(@trip, complete_signup: signup.signed_id(purpose: :complete_guest_details), anchor: "campsite-#{signup.campsite_id}")
  end
end
