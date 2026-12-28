require "test_helper"

class Admin::PermissionsControllerTest < ActionDispatch::IntegrationTest
  test "permissions are read only and available to Site and Technical Admins" do
    assign_role(users(:sam), :technical_admin)
    [ users(:alex), users(:sam) ].each do |actor|
      log_in_as actor
      get admin_permissions_path
      assert_response :success
      assert_select ".admin-nav a[aria-current=page][href=?]", admin_permissions_path, "Permissions"
      assert_select ".permissions form", count: 0
      assert_select ".permissions table", count: 4 do |tables|
        tables.each do |table|
          assert_equal [ "Task", "Super Admin", "Site Admin", "Technical Admin", "Finance Admin", "Trip Admin" ], table.css("th").map(&:text)
        end
      end
      assert_select ".permissions h3", "Campsite coordinators"
      assert_select ".permissions p", text: /first Super Admin/
    end
  end

  test "other roles and coordinators cannot browse the page or use its URL" do
    get admin_permissions_path
    assert_redirected_to new_session_path
    sam = users(:sam)
    log_in_as sam
    trips(:jtree).update!(campsite_coordinator: sam)
    [ nil, :finance_admin, :trip_admin ].each do |role|
      assign_role(sam, role) if role
      get admin_trips_path
      assert_select ".admin-nav a[href=?]", admin_permissions_path, count: 0
      get admin_permissions_path
      assert_redirected_to root_path
      get admin_permissions_path, as: :json
      assert_response :forbidden
    end
  end

  test "comparison matches the actual single-role policies" do
    tasks = Admin::PermissionsHelper::TASKS.values.flatten(1).to_h { |task, *values| [ task, values ] }
    %i[platform_admin super_admin technical_admin finance_admin trip_admin].each_with_index do |slug, index|
      actor = users(:sam)
      actor.roles = [ roles(slug) ]
      assert_equal roles(slug).name, Admin::PermissionsHelper::ROLE_LABELS[index]
      assert_equal JobSchedulePolicy.new(actor, JobSchedule).update?, tasks["Jobs"][index] == "Schedule and run"
      assert_equal TripPolicy.new(actor, Trip).analytics?, tasks["Analytics"][index].present?
      assert_equal UserPolicy.new(actor, User).manage_payment_provider?, tasks["Individual payment providers"][index] == "Edit"
      assert_equal UserPolicy.new(actor, User).view_payment_provider?, tasks["Individual payment providers"][index].present?
      assert_equal UserPolicy.new(actor, User).manage_reimbursement_account?, tasks["Reimbursement accounts"][index].present?
      settings = SiteSettingPolicy.new(actor, SiteSetting)
      assert_equal settings.update_payment_provider?, tasks["Club payment provider"][index] == "Edit"
      assert_equal settings.update_processing_fees?, tasks["Campsite processing fees"][index].present?
      assert_equal CampsiteReimbursementPolicy.new(actor, CampsiteReimbursement).index?, tasks["Campsite reimbursements"][index].present?
      assert_equal ReimbursementRequestPolicy.new(actor, ReimbursementRequest).campsite_review?, tasks["Campsite Review"][index].present?
      assert_equal ReimbursementRequestPolicy.new(actor, ReimbursementRequest).index?, tasks["Reimbursement requests"][index] == "View, deny and pay"
      trip = TripPolicy.new(actor, trips(:jtree))
      assert_equal trip.view_campsite_cancellations?, tasks["Campsite cancellations"][index].present?
      assert_equal trip.reimburse_campsites?, tasks["Campsite cancellations"][index] == "Request and review"
      assert_equal trip.reimburse_campsites?, tasks["Campsite reimbursements"][index] == "View and pay"
    end
  end
end
