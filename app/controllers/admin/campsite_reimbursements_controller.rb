require "csv"

class Admin::CampsiteReimbursementsController < Admin::BaseController
  REIMBURSEMENT_FILTERS = %w[unreimbursed reimbursed all].freeze

  def index
    authorize CampsiteReimbursement
    no_store
    @selected_reimbursement_filters = selected_reimbursement_filters

    campsites = Campsite
      .joins(:trip, :campground)
      .where(trips: { trip_type: "camping", deleted_at: nil })
    campsites = filter_campsites(campsites)

    ordered_campsites = campsites
      .preload(
        :campground,
        :campsite_cancellation,
        :reimbursement_request,
        { registered_by: :payout_destination },
        { campsite_reimbursement: { attempts: :initiated_by } },
        :registration_reimbursed_by,
        :registration_reimbursement_recorded_by,
        trip: :campsite_coordinator
      )
      .order("trips.start_date ASC", "trips.name ASC", "campgrounds.name ASC", "campsites.site_number ASC")

    respond_to do |format|
      format.html do
        @campsites_by_trip = ordered_campsites.group_by(&:trip)
      end
      format.csv do
        send_data campsite_reimbursements_csv(ordered_campsites),
          filename: "campsite-reimbursements-#{Date.current.iso8601}.csv",
          type: "text/csv; charset=utf-8"
      end
    end
  end

  def payment_link
    authorize CampsiteReimbursement, :index?
    no_store
    site = Campsite.find(params[:id])
    authorize site.trip, :reimburse_campsites?
    version = site.payment_link_version
    return head :conflict unless version && request.headers["X-Reimbursement-Version"] == version

    destination = site.registered_by.payout_destination
    return render json: { legacyPaypal: true } if destination.wallet == "paypal" && !destination.paypal_me?
    return render json: {} unless destination.paypal_me? || helpers.venmo_prefill_available?(destination)

    details = { recipient: destination.identifier_for_payout, amount: helpers.reimbursement_decimal_amount(site) }
    details[:note] = helpers.payment_link_note(site, destination) unless destination.paypal_me?
    render json: details
  end

  private

  def selected_reimbursement_filters
    return [ "unreimbursed" ] if params[:filters].blank?

    selected = Array(params[:reimbursement_status]).flat_map { |status| status.to_s.split(",") }.select { |status| status.in?(REIMBURSEMENT_FILTERS) }.uniq
    selected.presence || [ "unreimbursed" ]
  end

  def filter_campsites(campsites)
    return campsites if @selected_reimbursement_filters.include?("all")

    reimbursed = <<~SQL.squish
      (EXISTS (
        SELECT 1 FROM campsite_reimbursements r
        JOIN campsite_reimbursement_attempts a ON a.campsite_reimbursement_id = r.id
        WHERE r.campsite_id = campsites.id AND a.status = 'succeeded'
      ) OR (
        campsites.registration_reimbursed_at IS NOT NULL AND NOT EXISTS (
          SELECT 1 FROM campsite_reimbursements r WHERE r.campsite_id = campsites.id
        )
      ))
    SQL
    conditions = []
    if @selected_reimbursement_filters.include?("unreimbursed")
      conditions << <<~SQL.squish
        (NOT #{reimbursed} AND NOT EXISTS (
          SELECT 1 FROM campsite_cancellations cc WHERE cc.campsite_id = campsites.id
        ) AND NOT EXISTS (
          SELECT 1 FROM reimbursement_requests rr WHERE rr.campsite_id = campsites.id AND rr.status = 'denied'
        ) AND (campsites.registration_fee_cents > 0 OR EXISTS (
          SELECT 1 FROM campsite_reimbursements r WHERE r.campsite_id = campsites.id
        )))
      SQL
    end
    if @selected_reimbursement_filters.include?("reimbursed")
      conditions << reimbursed
    end

    campsites.where(conditions.join(" OR "))
  end

  def campsite_reimbursements_csv(campsites)
    CSV.generate(headers: true) do |csv|
      csv << [
        "Trip",
        "Trip Start",
        "Trip End",
        "Campground",
        "Site Number",
        "Registered by",
        "Fees paid",
        "Reimbursed",
        "Reimbursed On",
        "Payout Status",
        "Payout Method",
        "Payout Fee"
      ]

      campsites.each do |campsite|
        csv << [
          campsite.trip.name,
          campsite.trip.start_date.iso8601,
          campsite.trip.end_date.iso8601,
          campsite.campground.name,
          campsite.site_number,
          campsite.registered_by&.full_name || "None",
          format("%.2f", campsite.registration_fee_cents.to_i / 100.0),
          campsite.registration_reimbursed? ? "Yes" : "No",
          campsite.reimbursement_date&.iso8601,
          campsite.reimbursement_attempt&.status_label,
          (campsite.registration_reimbursement_method_label unless campsite.reimbursement_attempt&.retracted?),
          campsite.reimbursement_attempt&.provider_fee_cents&.then { |fee| format("%.2f", fee / 100.0) }
        ]
      end
    end
  end
end
