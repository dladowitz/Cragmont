require "test_helper"

class ReimbursementReviewMailerTest < ActionMailer::TestCase
  include Rails.application.routes.url_helpers

  setup do
    @reviewer = users(:alex)
    @subscription = ReimbursementSubscription.create!(user: @reviewer, inbox: :campsite_review)
    @member = users(:sam)
    @member.create_payout_destination!(wallet: "venmo", identifier: "private-wallet", confirmed_at: Time.current)
    @fields = { arrival_date: "2027-07-11", checkout_date: "2027-07-13", fees_paid: "84.25",
      created_at: Time.utc(2027, 7, 1, 2, 15) }
  end

  test "both formats include reservation details and one protected review link without private payment data" do
    files = 2.times.map { |n| { io: File.open(Rails.root.join("public/icon.png")), filename: "private-file-#{n}.png" } }
    record = @member.reimbursement_requests.create!(**@fields, campground: campgrounds(:upper_pines),
      campsite_number: "204", registration_number: "REG-204", receipts: files)
    message = notification(record)
    assert_equal "New campsite reservation for review: Upper Pines, site 204", message.subject
    assert_equal [ @reviewer.email ], message.to
    assert_empty message.attachments
    html = Nokogiri::HTML(message.html_part.body.decoded)
    text = message.text_part.body.decoded
    assert_equal "New campsite reservation for review", html.at_css("h1").text.strip
    assert_includes text, "New campsite reservation for review"
    details = { "Requested by" => @member.full_name,
      "Campground" => "Upper Pines", "Location" => "Yosemite National Park", "Campsite #" => "204",
      "Arrival" => "July 11, 2027", "Checkout" => "July 13, 2027",
      "Fees paid" => "$84.25", "Supporting documents" => "2" }
    assert_equal details, html.css("th[scope=row]").to_h { |th| [ th.text.strip, th.next_element.text.strip ] }
    details.each { |label, value| assert_includes text, "#{label}: #{value}" }
    url = html.css("a").find { |link| link.text.strip == "Review campsite reservation" }["href"]
    assert_equal edit_admin_campsite_review_path(record), URI(url).path
    assert_includes text, url
    assert_not_includes text, "View details to pay or record reimbursement"
    [ text, message.html_part.body.decoded ].each do |body|
      assert_not_includes body, "Sign in to Cragmont to review the request and any supporting documents."
      assert_no_match(/Submitted|June 30, 2027|7:15 PM PDT|Registration #|Registration number|REG-204|Status|Awaiting campsite review|Added to Trip by|Not yet added/i, body)
      assert_no_match(%r{private-wallet|private-file|/active_storage/|/receipts/|#{Regexp.escape(@member.email)}}, body)
    end
  end

  test "missing numbers and documents, partial attribution and no submission time" do
    record = @member.reimbursement_requests.create!(**@fields, campground: campgrounds(:hidden_valley),
      created_at: Time.utc(2027, 1, 1, 2), last_confirmed_by: @reviewer, field_confirmations: { user: @reviewer.id })
    message = notification(record)
    assert_equal "New campsite reservation for review: Hidden Valley", message.subject
    [ message.text_part.body.decoded, Nokogiri::HTML(message.html_part.body.decoded).text ].each do |body|
      assert_equal 1, body.scan("Not provided").size
      assert_not_includes body, "December 31, 2026 6:00 PM PST"
      assert_includes body, @reviewer.full_name
      assert_includes body, "Confirmed by"
      assert_not_includes body, "Campsite details confirmed by"
      assert_match(/Supporting documents:?\s+0/, body)
    end
    record.update!(campsite_number: "Campsite #007B", registration_number: "A & B <test>")
    message = notification(record)
    assert_equal "New campsite reservation for review: Hidden Valley, site 007B", message.subject
    assert_not_includes message.text_part.body.decoded, "A & B <test>"
    assert_not_includes message.html_part.body.decoded, "A &amp; B &lt;test&gt;"
  end

  test "Finance sees confirmed campsite details and the linked trip without trip attribution" do
    finance_subscription
    record = @member.reimbursement_requests.create!(**@fields, campground: campgrounds(:hidden_valley),
      registration_number: "REG-55", last_confirmed_by: @reviewer,
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @reviewer.id })
    message = notification(record)
    assert_equal "Campsite reimbursement ready for finance: Hidden Valley", message.subject
    assert_finance_message(message, record, "Campsite details confirmed by" => @reviewer.full_name,
      "Registration #" => "REG-55", "Campsite #" => "Not provided", "Fees paid" => "$84.25", "Supporting documents" => "0")
    site = campsites(:yosemite_a)
    site.update!(registered_by: @member, registration_fee: "84.25", site_number: "204")
    creator = User.create!(first_name: "Synthetic", last_name: "Organizer", password: "password", roles: [ roles(:trip_admin) ])
    record.update!(campsite: site, campsite_created_by: creator)
    message = notification(record)
    assert_equal "Campsite reimbursement ready for finance: Hidden Valley, site 204", message.subject
    assert_finance_message(message, record, "Campsite #" => "204", "Trip" => site.trip.name)
  end

  test "Finance receives the full expense, optional payee and count without payment contacts or files" do
    finance_subscription
    description = "Club dinner & supplies. ".ljust(990, "a") + "Last item."
    record = @member.reimbursement_requests.create!(request_type: "club_expense", fees_paid: "84.25",
      created_at: @fields[:created_at], expense_date: "2027-06-29", paid_to: "Summit Market", description: description,
      receipts: [ { io: File.open(Rails.root.join("public/icon.png")), filename: "private-file.png" } ])
    [ { wallet: "paypal", paypal_recipient_type: "PAYPAL_ME", identifier: "PrivateHandle" },
      { wallet: "paypal", paypal_recipient_type: "EMAIL", identifier: "private-email@example.test" },
      { wallet: "venmo", venmo_recipient_type: "PHONE", identifier: "+14155550123" } ].each do |destination|
      @member.payout_destination.update!(**destination, confirmed_at: Time.current)
      message = notification(record)
      assert_equal "Club expense ready for finance — Summit Market", message.subject
      assert_equal "Club expense ready for finance", Nokogiri::HTML(message.html_part.body.decoded).at_css("h1").text.strip
      assert_equal "Club expense ready for finance", message.text_part.body.decoded.lines.map(&:strip).reject(&:empty?).third
      assert_finance_message(message, record, "Original expense paid to" => "Summit Market", "Description" => description,
        "Expense date" => "June 29, 2027", "Amount" => "$84.25", "Supporting documents" => "1")
    end
    record.update!(paid_to: nil)
    assert_equal "Club expense ready for finance", notification(record).subject
    assert_finance_message(notification(record), record, "Original expense paid to" => "Not provided")
  end

  private

  def finance_subscription
    @reviewer.roles << roles(:finance_admin)
    @subscription = ReimbursementSubscription.create!(user: @reviewer, inbox: :finance)
  end

  def assert_finance_message(message, record, expected)
    assert_empty message.attachments
    html = Nokogiri::HTML(message.html_part.body.decoded)
    text = message.text_part.body.decoded
    instruction = "Sign in to Cragmont to review the request and any supporting documents."
    if record.club_expense?
      [ html.text, text ].each do |body|
        assert_not_includes body, instruction
        assert_no_match(/Status|Pending/, body)
      end
    else
      [ html.text, text ].each do |body|
        assert_not_includes body, instruction
        assert_no_match(/Status|Pending|Added to Trip by|Not yet added|Not recorded|Synthetic Organizer/, body)
      end
      assert_equal "Campsite reimbursement ready for finance", html.at_css("h1").text.strip
      assert_equal "Campsite reimbursement ready for finance", text.lines.map(&:strip).reject(&:empty?).third
    end
    rows = html.css("th[scope=row]").to_h { |th| [ th.text.strip, th.next_element.text.strip ] }
    expected.merge("Requested by" => @member.full_name, "Submitted" => "June 30, 2027 7:15 PM PDT").each do |label, value|
      assert_equal value, rows[label]
      assert_includes text, "#{label}: #{value}"
    end
    action = "View details to pay or record reimbursement"
    url = html.css("a").find { |link| link.text.strip == action }["href"]
    assert_equal edit_admin_reimbursement_request_path(record), URI(url).path
    assert_nil URI(url).query
    assert_includes text.lines.map(&:strip).each_cons(2).to_a, [ action, url ]
    [ message.subject, text, message.html_part.body.decoded ].each do |part|
      assert_no_match(%r{private-wallet|private-file|PrivateHandle|private-email|4155550123|paypal|venmo|/active_storage/|/receipts/}i, part)
    end
  end

  def notification(record)
    ReimbursementReviewMailer.new_request(record.id, @subscription.id).message
  end
end
