module Admin::NavigationHelper
  def admin_navigation_link(label, path)
    current = admin_section?(path) ? (current_page?(path) ? "page" : "location") : nil
    link_to label, path, aria: { current: current }
  end

  def admin_section?(path)
    return true if request.path == path || request.path.start_with?("#{path}/")

    case path
    when admin_content_path
      %w[content_pages trip_details_email_templates].include?(controller_name)
    when admin_help_requests_path
      controller_name == "help_notification_subscribers"
    end
  end

  def admin_finance_links
    links = {}
    links["Payment Settings"] = admin_payment_settings_path if policy(SiteSetting).payment_settings?
    links["Reimbursement Requests"] = admin_reimbursement_requests_path if policy(ReimbursementRequest).index?
    links["Campsite Reimbursements"] = admin_campsite_reimbursements_path
    links
  end

  def admin_navigation_groups
    backend = {}
    backend["Analytics"] = admin_analytics_path if policy(Trip).analytics?
    backend["Jobs"] = admin_jobs_path if policy(JobSchedule).index?
    support = { "Help" => admin_help_requests_path, "How-To" => admin_how_tos_path }
    { "Finances" => admin_finance_links, "Club" => admin_club_links, "Support" => support, "Backend" => backend }.reject { |_, links| links.empty? }
  end

  def admin_club_links
    links = {}
    links["Users"] = admin_users_path if policy(User).index?
    links["Trip Reports"] = admin_trip_reports_path if policy(TripReport).index?
    links["Page Copy"] = admin_content_path if policy(ContentPage).index?
    links["Partners"] = admin_partner_companies_path if policy(PartnerCompany).index?
    links["Campgrounds"] = admin_campgrounds_path if policy(Campground).index?
    links
  end
end
