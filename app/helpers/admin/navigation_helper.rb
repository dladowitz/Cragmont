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

  def admin_management_links
    links = {}
    links["Content"] = admin_content_path if policy(ContentPage).index?
    links["Partners"] = admin_partner_companies_path if policy(PartnerCompany).index?
    links["Campgrounds"] = admin_campgrounds_path if policy(Campground).index?
    links
  end
end
