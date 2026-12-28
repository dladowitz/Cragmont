module Admin::NavigationHelper
  def admin_account_label(account)
    "#{account.full_name} (#{account.email.presence || "User ##{account.id}"})"
  end

  def admin_navigation_link(label, path)
    current = admin_section?(path) ? (current_page?(path) ? "page" : "location") : nil
    link_to label, path, aria: { current: current }
  end

  def admin_section?(path)
    if controller_name == "how_tos"
      public_article = @how_to ? @how_to.public_guide? : @public_guides
      return path == (public_article ? admin_how_tos_path(section: "public") : admin_how_tos_path)
    end

    # The bookmarked cancellation URL is nested under Campsite Reimbursements.
    return path == admin_campsite_cancellations_path if controller_name == "campsite_cancellations"

    return true if request.path == path || request.path.start_with?("#{path}/")

    case path
    when admin_sensitive_admins_path
      controller_name == "sensitive_admins"
    when admin_content_path
      %w[content_pages trip_details_email_templates].include?(controller_name)
    when admin_help_requests_path
      controller_name == "help_notification_subscribers"
    end
  end

  def admin_finance_links
    links = {}
    links["Reimbursement Requests"] = admin_reimbursement_requests_path if policy(ReimbursementRequest).index?
    links["Campsite Reimbursements"] = admin_campsite_reimbursements_path if policy(CampsiteReimbursement).index?
    links["Payment Settings"] = admin_payment_settings_path if policy(SiteSetting).payment_settings?
    links
  end

  def admin_navigation_groups
    backend = {}
    backend["Analytics"] = admin_analytics_path if policy(Trip).analytics?
    backend["Jobs"] = admin_jobs_path if policy(JobSchedule).index?
    backend["Memory / Storage"] = admin_memory_path if policy(ProcessMemory).show?
    backend["Waiver versions"] = admin_waiver_versions_path if policy(Waiver).history?
    backend["Sensitive Admins"] = admin_sensitive_admins_path if policy(:sensitive_admin).index?
    backend["Deleted Users"] = admin_deleted_users_path if policy(User).manage_deleted?
    backend["Permissions"] = admin_permissions_path if policy(:permission).index?
    support = current_user.general_admin_access? ? { "Help" => admin_help_requests_path, "How-Tos" => { "Public Articles" => admin_how_tos_path(section: "public"),
      "Admin Articles" => admin_how_tos_path } } : {}
    { "Trips" => admin_trip_links, "Club" => admin_club_links, "Finances" => admin_finance_links, "Support" => support, "Backend" => backend }.reject { |_, links| links.empty? }
  end

  def admin_trip_links
    links = {}
    links["Trips"] = admin_trips_path if policy(Trip).index?
    links["Trip Reports"] = admin_trip_reports_path if policy(TripReport).index?
    links["Campsite Review"] = admin_campsite_reviews_path if policy(ReimbursementRequest).campsite_review?
    links["Cancellations"] = admin_campsite_cancellations_path if policy(Trip).view_campsite_cancellations?
    links
  end

  def admin_club_links
    links = {}
    links["Users"] = admin_users_path if policy(User).index?
    links["Page Copy"] = admin_content_path if policy(ContentPage).index?
    links["Campgrounds"] = admin_campgrounds_path if policy(Campground).index?
    links["Partners"] = admin_partner_companies_path if policy(PartnerCompany).index?
    links["Waivers"] = admin_waivers_path if policy(Waiver).index?
    links
  end
end
