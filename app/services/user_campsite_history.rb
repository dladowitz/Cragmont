class UserCampsiteHistory
  FILTERS = {
    "all" => "All", "not_reimbursed" => "Not reimbursed",
    "reimbursed" => "Reimbursed", "cancellations" => "Cancellations"
  }.freeze
  PER_PAGE = 10

  attr_reader :filter, :counts, :page, :pages, :sites, :outstanding_sites

  def initialize(user, params)
    @filter = params[:campsite_filter].presence_in(FILTERS.keys) || "all"
    owned = user.registered_campsites
    @outstanding_sites = find_outstanding_sites(user, owned)
    # A cancellation remains attached through confirmation, refunds and settlement.
    cancellations = owned.where.associated(:campsite_cancellation)
    remaining = owned.where.missing(:campsite_cancellation)
    reimbursed = remaining.registration_reimbursed
    total = owned.count
    canceled = cancellations.count
    received = reimbursed.count
    @counts = { "cancellations" => canceled, "not_reimbursed" => total - canceled - received,
      "reimbursed" => received, "all" => total }

    filtered = case filter
    when "cancellations" then cancellations
    when "reimbursed" then reimbursed
    when "not_reimbursed" then remaining.where.not(id: reimbursed.select(:id))
    else owned
    end
    @pages = [ counts.fetch(filter).fdiv(PER_PAGE).ceil, 1 ].max
    @page = params[:campsite_page].to_s.to_i.clamp(1, pages)
    @sites = filtered.order(arrival_date: :desc, id: :desc).offset((page - 1) * PER_PAGE).limit(PER_PAGE)
      .preload(:trip, :campground, :reimbursement_request, :registration_reimbursement_recorded_by, :registration_reimbursed_by,
        campsite_cancellation: [ :holder, :reimbursement_attempt, { fee_request: { campsite_reimbursement: :attempts } } ],
        campsite_reimbursement: { attempts: [ :initiated_by, :manual_sender ] }).to_a
    @acknowledgments = user.campsite_acknowledgments.where(campsite_id: sites.map(&:id)).index_by(&:campsite_id)
  end

  def acknowledgment_for(site)
    @acknowledgments[site.id]
  end

  def query(page: self.page)
    { campsite_filter: filter, campsite_page: (page if page > 1) }.compact
  end

  # Rows are newest first. If the changed site disappeared, follow the list down,
  # or fall back to the previous row when the last result was removed.
  def focus_after(changed)
    sites.find do |site|
      site.arrival_date < changed.arrival_date || (site.arrival_date == changed.arrival_date && site.id <= changed.id)
    end || sites.last
  end

  private

  # The attention section covers the holder's full history on every tab and page.
  # Only the current payment attempt can still require action.
  def find_outstanding_sites(user, owned)
    cancellations = CampsiteCancellation.where(holder: user, paid_at: nil, reviewed_at: nil, no_refund_reported_at: nil)
      .where("confirmed_at IS NULL OR reimbursed_cents > 0").select(:campsite_id)
    payouts = CampsiteReimbursement.joins(:attempts).merge(CampsiteReimbursementAttempt.automated
      .where(recipient: user, status: %w[unclaimed blocked returned failed])).select(:campsite_id)

    owned.where(id: cancellations).or(owned.where(id: payouts)).order(:arrival_date, :id)
      .preload(:campground, :reimbursement_request, campsite_cancellation: [ :holder, :reimbursement_attempt ],
        campsite_reimbursement: :attempts).select do |site|
      cancellation = site.campsite_cancellation
      if cancellation
        cancellation.holder_action_required?(user)
      else
        attempt = site.reimbursement_attempt
        attempt&.automated? && attempt.recipient_id == user.id && (!site.reimbursement_request || site.reimbursement_request.pending?) &&
          (attempt.status.in?(%w[unclaimed blocked returned]) || (attempt.status == "failed" && attempt.provider_item_id?))
      end
    end
  end
end
