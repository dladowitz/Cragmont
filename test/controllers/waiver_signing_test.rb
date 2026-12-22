require "test_helper"

class WaiverSigningTest < ActionDispatch::IntegrationTest
  setup do
    @admin = assign_role(users(:alex), :platform_admin)
    @signer = users(:sam)
    @draft = waiver_versions(:upcoming)
    @draft.update!(description: "Test", acknowledgement: "Version **two**", release: "## New release\n\n- First\n- Second")
    @signature = { waiver_signature_data: SIGNATURE_DATA_URL, waiver_acknowledged_at: Time.current.iso8601 }
    log_in_as @signer
  end

  test "advance trip signup pins the document at opening and retains annual credit after publication" do
    travel_to Time.zone.local(2026, 12, 15)
    trip = outing("2027-01-10")
    get waiver_trip_path(trip)
    assert_response :success
    html = response.parsed_body.fetch("acknowledgement")
    assert_includes html, "2027 · v1.000"
    original_ref = Nokogiri::HTML5.fragment(html).at_css("input")["value"]
    @draft.publish!(@admin, expected_lock: @draft.lock_version)
    post trip_day_trip_signup_path(trip), params: { waiver_reference: original_ref, day_trip_signup: @signature }
    signed = @signer.current_waiver_for_year(2027)
    assert_equal "v1.000", signed.version_label
    assert_equal TripSignupWaiver.text, signed.waiver_text
    assert signed.document.attached?
    next_trip = outing("2027-02-10")
    get waiver_trip_path(next_trip)
    assert_includes response.parsed_body["acknowledgement"], "v2.000"
    assert response.parsed_body["current"]
    assert_no_difference "Waiver.count" do
      post trip_day_trip_signup_path(next_trip), params: { day_trip_signup: { with_minor: "0" } }
    end
    assert next_trip.day_trip_signups.sole.waiver_signed?
    travel 1.minute
    WaiverReset.issue!(@admin, 0)
    assert next_trip.day_trip_signups.reload.sole.waiver_signed?
    assert_nil @signer.current_waiver_for_year(2027)
    new_booking = outing("2027-04-01").day_trip_signups.create!(user: @signer, status: "confirmed", climbing_abilities: [ "none" ])
    assert_not new_booking.waiver_signed?
    get new_profile_waiver_path
    assert_select ".waiver-signature-actions .waiver-signing-note strong", text: "2026 · v1.000"
  end

  test "publishing and resetting while a participant signs preserves both sections without renewing credit" do
    travel_to Time.zone.local(2027, 1, 1)
    @draft.publish!(@admin, expected_lock: 1)
    token = @signer.signed_id(purpose: :standalone_waiver_request)
    get waiver_request_path(token)
    reference = css_select("input[name='waiver_reference']").first["value"]
    assert_select ".waiver-intro strong", text: "two"
    assert_select ".waiver-signature-actions .waiver-signing-note", text: /every calendar year.*sign again that year/m
    assert_select ".waiver-signing-note", count: 1
    assert_select ".waiver-text li", count: 2
    minor = WaiverVersion.start_draft!(@draft, major_release: false)
    minor.update!(description: "Update", acknowledgement: "Changed")
    minor.publish!(@admin, expected_lock: 1)
    WaiverReset.issue!(@admin, 0)
    post waiver_request_path(token), params: { waiver_reference: reference, waiver: @signature }
    copy = @signer.waivers.sole
    assert_equal @draft, copy.waiver_version
    assert_equal @draft.acknowledgement, copy.waiver_acknowledgement_text
    assert_equal @draft.release, copy.waiver_text
    assert copy.document.download.start_with?("%PDF")
    assert_nil @signer.current_waiver_for_year(2027)
    get new_profile_waiver_path
    assert_select ".waiver-signature-actions .waiver-signing-note strong", text: "2027 · v2.001"
    reference = css_select("input[name='waiver_reference']").first["value"]
    post profile_waiver_path, params: { waiver_reference: reference, waiver: @signature }
    assert_equal minor, @signer.current_waiver_for_year(2027).waiver_version
  end

  test "cross-user, cross-trip, missing and tampered references cannot stand in for a new signature" do
    travel_to Time.zone.local(2027, 1, 1)
    @draft.publish!(@admin, expected_lock: 1)
    wrong_user = WaiverSigning.new(user: @admin).reference
    wrong_trip = WaiverSigning.new(user: @signer, trip: outing("2027-01-05")).reference
    [ wrong_user, wrong_trip, nil, "modified" ].each do |reference|
      assert_no_difference "Waiver.count" do
        post profile_waiver_path, params: { waiver_reference: reference, waiver: @signature }
      end
      assert_match(/reopen/, flash[:alert])
    end
  end

  private

  def outing(date)
    Trip.create!(trip_type: "gym_outing", name: "Gym #{date}", location: "Climbing gym",
      start_date: date, meeting_time: "18:00", end_time: "20:00", status: "published", participant_capacity: 12)
  end
end
