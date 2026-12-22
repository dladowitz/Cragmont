require "test_helper"

class Admin::ContentControllerTest < ActionDispatch::IntegrationTest
  setup do
    log_in_as(users(:alex))
  end

  %i[platform_admin super_admin].each do |role|
    test "#{Role::NAMES.fetch(role.to_s)} can open and save every item in Page Copy" do
      delete session_url
      log_in_as(assign_role(users(:sam), role))
      get admin_content_url
      assert_response :success
      links = css_select(".content-action-list a").map { |a| a["href"] }
      ContentPage::DEFAULT_PAGES.each_key do |slug|
        assert_includes links, edit_admin_content_page_path(slug)
        get edit_admin_content_page_url(slug)
        assert_response :success
        patch admin_content_page_url(slug), params: { content_page: { body: "Updated #{slug}" } }
        assert_redirected_to edit_admin_content_page_url(slug)
        assert_equal "Updated #{slug}", ContentPage.current!(slug).body
      end

      Admin::SiteContentController::CONTENT_FIELDS.each do |key, field|
        assert_includes links, edit_admin_site_content_path(key)
        get edit_admin_site_content_url(key)
        assert_response :success
        patch admin_site_content_url(key), params: { site_setting: { field[:attribute] => "Updated #{key}" } }
        assert_redirected_to edit_admin_site_content_url(key)
        assert_equal "Updated #{key}", SiteSetting.current.reload[field[:attribute]]
      end

      assert_includes links, admin_trip_details_email_templates_path
      get admin_trip_details_email_templates_url
      assert_response :success
      assert TripDetailsEmailTemplate.exists?
      TripDetailsEmailTemplate.find_each do |template|
        get edit_admin_trip_details_email_template_url(template)
        assert_response :success
        patch admin_trip_details_email_template_url(template), params: { trip_details_email_template: { body_markdown: "Updated trip email." } }
        assert_redirected_to edit_admin_trip_details_email_template_url(template)
        assert_equal "Updated trip email.", template.reload.body_markdown
      end
    end
  end

  test "super admin can view content hub" do
    get admin_content_url

    assert_response :success
    assert_select "h1.visually-hidden", "Page Copy"
    assert_select ".admin-nav a[href='#{admin_content_path}']", text: "Page Copy"
    assert_select "h2", "Page Copy"
    assert_select ".content-action-list a[href='#{edit_admin_content_page_path("what_to_expect")}']", text: "Edit What to Expect on a Camping Trip"
    assert_select ".content-action-list a[href='#{edit_admin_content_page_path("day_trip_what_to_expect")}']", text: "Edit What to Expect on a Day Trip"
    assert_select ".content-action-list a[href='#{edit_admin_content_page_path("how_to_think_about_safety")}']", text: "Edit How to Think About Safety page"
    assert_select ".content-action-list a[href='#{admin_trip_details_email_templates_path}']", text: "Edit Trip Details Email Templates"
    assert_select ".content-action-list a[href='#{edit_admin_site_content_path("liability_warning")}']", text: "Edit Liability Warning"
    assert_select ".content-action-list a[href='#{edit_admin_site_content_path("day_trip_safety_reminder")}']", text: "Edit Day Trip Safety Reminder"
    assert_select ".content-action-list a[href='#{edit_admin_content_page_path("class_reminder")}']", text: "Edit Class Reminder"
  end

  test "non super admin cannot view content hub" do
    delete session_url
    log_in_as(users(:sam))

    get admin_content_url

    assert_redirected_to root_url
    assert_equal "Wow, that was a whipper. You do not have permission to access that page.", flash[:alert]
  end

  test "trip admin only sees class reminder on content hub" do
    trip_admin = users(:sam)
    assign_role(trip_admin, :trip_admin)
    delete session_url
    log_in_as(trip_admin)

    get admin_content_url

    assert_response :success
    assert_select ".admin-nav a[href='#{admin_content_path}']", text: "Page Copy"
    assert_select ".content-action-list a[href='#{edit_admin_content_page_path("class_reminder")}']", text: "Edit Class Reminder"
    assert_select ".content-action-list a[href='#{edit_admin_content_page_path("what_to_expect")}']", count: 0
    assert_select ".content-action-list a[href='#{edit_admin_content_page_path("campsite_check_in")}']", count: 0
    patch admin_content_page_url("campsite_check_in"), params: { content_page: { body: "Unauthorized change" } }
    assert_redirected_to root_url
    assert_equal ContentPage::CAMPSITE_CHECK_IN_BODY, ContentPage.current!("campsite_check_in").body
    assert_select ".content-action-list a[href='#{admin_trip_details_email_templates_path}']", count: 0
  end
end
