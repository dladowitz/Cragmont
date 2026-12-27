require "test_helper"

class Admin::CampsitesControllerTest < ActionDispatch::IntegrationTest
  setup do
    users(:alex).roles = [ roles(:platform_admin) ]
    log_in_as(users(:alex))
  end

  test "can render new campsite form" do
    aaron = User.create!(first_name: "Aaron", last_name: "Zephyr", email: "aaron-campsite-picker@example.com", password: "password")
    zoe = User.create!(first_name: "Zoe", last_name: "Able", email: "zoe-campsite-picker@example.com", password: "password")

    get new_admin_trip_campsite_url(trips(:yosemite))

    assert_response :success
    assert_select "h1.visually-hidden"
    assert_select ".panel-header .eyebrow", text: "Add campsite"
    assert_select "#campsite_participant_capacity[required][value='6']:not([readonly])"
    assert_select "#campsite_car_capacity[required][value='2']:not([readonly])"
    assert_select ".panel-header", text: /Yosemite Valley Spring/
    assert_select ".registered-by-picker[data-controller='participant-picker']"
    assert_select "input[type='hidden'][name='campsite[registered_by_id]'][data-participant-picker-target='input'][value='']"
    assert_select "button.participant-picker-button[role='combobox']", text: "Unassigned"
    assert_select "input.participant-picker-search[placeholder='Search participants']"
    assert_select "button.participant-picker-option[data-value='']", text: "Unassigned"
    assert_select "button.participant-picker-option[data-value='#{users(:alex).id}']", text: "Alex Rivera"
    assert_operator response.body.index("data-value=\"#{aaron.id}\""), :<, response.body.index("data-value=\"#{zoe.id}\"")
    assert_select "label[for='campsite_campsite_url']", text: "Campsite URL"
    assert_select "input[type='url'][name='campsite[campsite_url]']:not([required])"
    assert_select "label[for='campsite_registered_by_id']", text: "Reserved by"
    assert_select "label[for='campsite_registration_fee']", text: "Reservation cost (generally paid by club member or participant)"
    assert_select "label[for='campsite_registration_number']", text: "Reservation number (required for recreation.gov campsites)"
    assert_select "input[name='campsite[registration_fee]']"
    assert_select "input[name='campsite[registration_number]']"
    assert_select "input[name='campsite[arrival_date]'][min='2026-06-12'][max='2026-06-15'][data-controller='date-picker'][data-action*='click->date-picker#show'][data-action*='focus->date-picker#show']"
    assert_select "input[name='campsite[checkout_date]'][min='2026-06-12'][max='2026-06-15'][data-controller='date-picker'][data-action*='click->date-picker#show'][data-action*='focus->date-picker#show']"
  end

  test "campsite defaults leave cleared values, zero and existing capacities alone" do
    site = campsites(:yosemite_a)
    site.update!(participant_capacity: 9, car_capacity: 3)
    get edit_admin_trip_campsite_path(site.trip, site)
    assert_select "#campsite_participant_capacity[value='9']"
    assert_select "#campsite_car_capacity[value='3']"
    post admin_trip_campsites_path(site.trip), params: { campsite: { participant_capacity: "", car_capacity: 0 } }
    assert_response :unprocessable_entity
    assert_select "#campsite_participant_capacity[value]:not([value=''])", count: 0
    assert_select "#campsite_car_capacity[value='0']"
  end

  test "can add campsite to trip" do
    assert_difference "Campsite.count", 1 do
      post admin_trip_campsites_url(trips(:yosemite)), params: {
        campsite: {
          campground_id: campgrounds(:upper_pines).id,
          registered_by_id: users(:sam).id,
          registration_fee: "84.25",
          registration_number: "YO-2026-A14",
          site_number: "A14",
          campsite_url: " https://www.recreation.gov/camping/campsites/12345 ",
          arrival_date: "2026-06-13",
          checkout_date: "2026-06-15",
          participant_capacity: 8,
          car_capacity: 2,
          notes: "Extra site."
        }
      }
    end

    assert_redirected_to admin_trip_url(trips(:yosemite))
    campsite = Campsite.order(:created_at).last
    assert_equal users(:sam), campsite.registered_by
    assert_equal 8425, campsite.registration_fee_cents
    assert_equal "YO-2026-A14", campsite.registration_number
    assert_equal "https://www.recreation.gov/camping/campsites/12345", campsite.campsite_url
  end

  test "rejects campsite dates outside trip dates" do
    assert_no_difference "Campsite.count" do
      post admin_trip_campsites_url(trips(:yosemite)), params: {
        campsite: {
          campground_id: campgrounds(:upper_pines).id,
          site_number: "A14",
          arrival_date: "2026-06-11",
          checkout_date: "2026-06-16",
          participant_capacity: 8,
          car_capacity: 2,
          notes: "Extra site."
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select ".form-errors", text: /Arrival date must be within the trip dates/
    assert_select ".form-errors", text: /Checkout date must be within the trip dates/
  end

  test "can render edit campsite form" do
    campsites(:yosemite_a).update!(registration_fee: "84.25")

    get edit_admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a))

    assert_response :success
    assert_select "h1.visually-hidden"
    assert_select ".panel-header", text: /Yosemite Valley Spring/
    assert_select ".form-actions input[type='submit']"
    assert_select "label[for='campsite_campsite_url']", text: "Campsite URL"
    assert_select "input[type='url'][name='campsite[campsite_url]']:not([required])"
    assert_select "label[for='campsite_registered_by_id']", text: "Reserved by"
    assert_select "label[for='campsite_registration_fee']", text: "Reservation cost (generally paid by club member or participant)"
    assert_select "label[for='campsite_registration_number']", text: "Reservation number (required for recreation.gov campsites)"
    assert_select ".registered-by-picker[data-controller='participant-picker']"
    assert_select "input[type='hidden'][name='campsite[registered_by_id]'][data-participant-picker-target='input'][value='#{campsites(:yosemite_a).registered_by_id}']"
    assert_select "button.participant-picker-button[role='combobox']", text: campsites(:yosemite_a).registered_by.full_name
    assert_select "button.participant-picker-option[data-value='']", text: "Unassigned"
    assert_select "input[name='campsite[registration_fee]'][value='84.25']"
    assert_select ".campsite-form-sections .campsite-form-section", count: 4
    assert_select ".campsite-form-section:nth-of-type(1)" do
      assert_select "select[name='campsite[campground_id]']"
      assert_select "input[name='campsite[site_number]']"
    end
    assert_select ".campsite-form-section:nth-of-type(2)" do
      assert_select "input[name='campsite[arrival_date]'][data-controller='date-picker'][data-action*='click->date-picker#show'][data-action*='focus->date-picker#show']"
      assert_select "input[name='campsite[checkout_date]'][data-controller='date-picker'][data-action*='click->date-picker#show'][data-action*='focus->date-picker#show']"
      assert_select "input[name='campsite[participant_capacity]']"
      assert_select "input[name='campsite[car_capacity]']"
    end
    assert_select ".campsite-form-section:nth-of-type(3)" do
      assert_select ".registered-by-picker[data-controller='participant-picker']"
      assert_select "input[name='campsite[registration_fee]']"
      assert_select "input[name='campsite[registration_number]']"
      assert_select ".form-grid > .field:nth-child(4) input#campsite_campsite_url"
    end
    assert_select ".campsite-form-section:nth-of-type(4)" do
      assert_select "textarea[name='campsite[notes]']"
    end
    assert_select ".form-actions a.button.secondary", text: "Cancel"
    assert_select ".form-actions .danger-form-action [data-controller='modal'] button.button.danger.secondary", text: "Delete campsite"
    assert_select "dialog.confirmation-modal", text: /Delete campsite\?/
    assert_select "button[form='delete-campsite-#{campsites(:yosemite_a).id}']", text: "Delete campsite"
    assert_select "form#delete-campsite-#{campsites(:yosemite_a).id}[action='#{admin_trip_campsite_path(trips(:yosemite), campsites(:yosemite_a))}'][method='post'].hidden-delete-form"
  end

  test "edit campsite form disables delete when campsite has participants" do
    create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))

    get edit_admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a))

    assert_response :success
    assert_select ".form-actions .danger-form-action .disabled-tooltip[aria-label='Cannot delete campsite with participants signed up. Remove them or move to the waitlist first']" do
      assert_select "button.button.danger.secondary[disabled]", text: "Delete campsite"
    end
    assert_select ".form-actions .danger-form-action [data-controller='modal']", count: 0
  end

  test "edit campsite form allows delete when only canceled payment history remains" do
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam), status: "canceled")
    signup.payments.create!(source: "manual", status: "refunded", amount_cents: 1000, refunded_amount_cents: 1000, manual_payment_method: "cash", manual_paid_at: Time.current, paid_at: Time.current)

    get edit_admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a))

    assert_response :success
    assert_select ".form-actions .danger-form-action [data-controller='modal'] button.button.danger.secondary", text: "Delete campsite"
    assert_select ".form-actions .danger-form-action .disabled-tooltip", count: 0
  end

  test "can update campsite" do
    patch admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a)), params: {
      campsite: {
        campground_id: campgrounds(:upper_pines).id,
        registered_by_id: users(:alex).id,
        registration_fee: "92.50",
        registration_number: "YO-2026-A12B",
        site_number: "A12B",
        arrival_date: campsites(:yosemite_a).arrival_date,
        checkout_date: campsites(:yosemite_a).checkout_date,
        participant_capacity: 7,
        car_capacity: 2,
        notes: campsites(:yosemite_a).notes
      }
    }

    assert_redirected_to admin_trip_url(trips(:yosemite))
    assert_equal "A12B", campsites(:yosemite_a).reload.site_number
    assert_equal 7, campsites(:yosemite_a).participant_capacity
    assert_equal users(:alex), campsites(:yosemite_a).registered_by
    assert_equal 9250, campsites(:yosemite_a).registration_fee_cents
    assert_equal "YO-2026-A12B", campsites(:yosemite_a).registration_number
  end

  test "edit a listing URL, preserve it on invalid input and clear it" do
    site = campsites(:yosemite_a)
    site.update!(campsite_url: "https://example.org/old")
    path = admin_trip_campsite_path(site.trip, site)
    url = "http://example.org/sites?id=42#details"
    patch path, params: { campsite: { campsite_url: url } }
    assert_redirected_to admin_trip_path(site.trip)
    assert_equal url, site.reload.campsite_url

    get edit_admin_trip_campsite_path(site.trip, site)
    assert_select "input#campsite_campsite_url[value=?]", url
    [ "javascript:alert(1)", "ftp://example.org/site", "https://", "/relative", "not a URL" ].each do |invalid|
      patch path, params: { campsite: { campsite_url: invalid } }
      assert_response :unprocessable_entity
      assert_select ".form-errors", text: /must be a valid http/
      assert_select "input#campsite_campsite_url[value=?]", invalid
      assert_equal url, site.reload.campsite_url
    end

    patch path, params: { campsite: { campsite_url: "  " } }
    assert_redirected_to admin_trip_path(site.trip)
    assert_nil site.reload.campsite_url
  end

  test "can record campsite registration reimbursement" do
    campsites(:yosemite_a).update!(registration_fee: "84.25")
    assign_role(users(:sam), :trip_admin)
    patch record_registration_reimbursement_admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a)), params: {
      manual_version: campsites(:yosemite_a).reload.manual_reimbursement_version,
      campsite: {
        registration_reimbursed_at: "2026-06-16",
        registration_reimbursed_by_id: users(:sam).id,
        registration_reimbursement_method: "venmo",
        registration_reimbursement_notes: "Venmo confirmation 123"
      }
    }

    assert_redirected_to admin_trip_url(trips(:yosemite))
    campsite = campsites(:yosemite_a).reload
    assert_equal Date.new(2026, 6, 16), campsite.reimbursement_completed_at.to_date
    assert_equal users(:sam), campsite.reimbursement_attempt.manual_sender
    assert_equal "venmo", campsite.reimbursement_attempt.method
    assert_equal users(:alex), campsite.reimbursement_attempt.initiated_by
    assert_equal "Venmo confirmation 123", campsite.reimbursement_attempt.manual_notes
  end

  test "can clear campsite registered by" do
    campsites(:yosemite_a).update!(registered_by: users(:alex))

    patch admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a)), params: {
      campsite: {
        campground_id: campgrounds(:upper_pines).id,
        registered_by_id: "",
        registration_number: campsites(:yosemite_a).registration_number,
        site_number: campsites(:yosemite_a).site_number,
        arrival_date: campsites(:yosemite_a).arrival_date,
        checkout_date: campsites(:yosemite_a).checkout_date,
        participant_capacity: campsites(:yosemite_a).participant_capacity,
        car_capacity: campsites(:yosemite_a).car_capacity,
        notes: campsites(:yosemite_a).notes
      }
    }

    assert_redirected_to admin_trip_url(trips(:yosemite))
    assert_nil campsites(:yosemite_a).reload.registered_by
  end

  test "can allow direct signup until a campsite fills again" do
    campsite = campsites(:yosemite_a)
    campsite.lock_signups!

    patch enable_direct_signups_admin_trip_campsite_url(trips(:yosemite), campsite)

    assert_redirected_to admin_trip_url(trips(:yosemite), anchor: "admin-campsite-#{campsite.id}")
    assert_equal "On belay! Direct signup will be open for Upper Pines site A12 until it fills again.", flash[:notice]
    assert campsite.reload.direct_signups_enabled_until_full?
    assert_not campsite.signups_locked?
  end

  test "can put a campsite into waitlist mode" do
    campsite = campsites(:yosemite_a)
    campsite.enable_direct_signups_until_full!

    patch enable_waitlist_mode_admin_trip_campsite_url(trips(:yosemite), campsite)

    assert_redirected_to admin_trip_url(trips(:yosemite), anchor: "admin-campsite-#{campsite.id}")
    assert_equal "On belay! Upper Pines site A12 is using the waitlist.", flash[:notice]
    assert_not campsite.reload.direct_signups_enabled_until_full?
    assert campsite.signups_locked?
  end

  test "assigned campsite coordinator can change campsite signup mode" do
    coordinator = users(:sam)
    trip = trips(:yosemite)
    campsite = campsites(:yosemite_a)
    trip.update!(campsite_coordinator: coordinator)
    campsite.lock_signups!
    delete session_url
    log_in_as(coordinator)

    patch enable_direct_signups_admin_trip_campsite_url(trip, campsite)

    assert_redirected_to admin_trip_url(trip, anchor: "admin-campsite-#{campsite.id}")
    assert campsite.reload.direct_signups_enabled_until_full?
  end

  test "finance admin cannot change campsite signup mode" do
    finance_user = users(:sam)
    trip = trips(:yosemite)
    campsite = campsites(:yosemite_a)
    assign_role(finance_user, :finance_admin)
    campsite.lock_signups!
    delete session_url
    log_in_as(finance_user)

    patch enable_direct_signups_admin_trip_campsite_url(trip, campsite)

    assert_redirected_to root_url
    assert_equal "Wow, that was a whipper. You do not have permission to access that page.", flash[:alert]
    assert_not campsite.reload.direct_signups_enabled_until_full?
    assert campsite.signups_locked?
  end

  test "deleted trip cannot change campsite signup mode" do
    trip = trips(:yosemite)
    campsite = campsites(:yosemite_a)
    campsite.lock_signups!
    trip.update_columns(deleted_at: Time.current)

    patch enable_direct_signups_admin_trip_campsite_url(trip, campsite)

    assert_redirected_to admin_trip_url(trip)
    assert_equal "Restore this trip before making changes.", flash[:alert]
    assert_not campsite.reload.direct_signups_enabled_until_full?
    assert campsite.signups_locked?
  end

  test "can delete campsite" do
    assert_difference "Campsite.count", -1 do
      delete admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a))
    end

    assert_redirected_to admin_trip_url(trips(:yosemite))
  end

  test "can delete campsite with only canceled payment history" do
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam), status: "canceled")
    signup.payments.create!(source: "manual", status: "refunded", amount_cents: 1000, refunded_amount_cents: 1000, manual_payment_method: "cash", manual_paid_at: Time.current, paid_at: Time.current)

    assert_difference "Campsite.count", -1 do
      assert_no_difference "CampsiteSignup.count" do
        delete admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a))
      end
    end

    assert_redirected_to admin_trip_url(trips(:yosemite))
    assert_nil signup.reload.campsite
  end

  test "reimbursement history without a request blocks deletion with the real reason" do
    site = campsites(:yosemite_a)
    site.create_campsite_reimbursement!
    get edit_admin_trip_campsite_path(site.trip, site)
    assert_select ".disabled-tooltip[aria-label*='reimbursement history']"
    assert_no_difference "Campsite.count" do
      delete admin_trip_campsite_path(site.trip, site)
    end
    assert_match(/reimbursement history/, flash[:alert])
  end

  test "cannot delete campsite with participants signed up" do
    create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))

    assert_no_difference "Campsite.count" do
      delete admin_trip_campsite_url(trips(:yosemite), campsites(:yosemite_a))
    end

    assert_redirected_to admin_trip_url(trips(:yosemite))
    assert_equal "Cannot delete campsite with participants signed up. Remove them or move to the waitlist first", flash[:alert]
  end
end
