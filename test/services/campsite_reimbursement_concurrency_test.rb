require "test_helper"

class CampsiteReimbursementConcurrencyTest < ActiveSupport::TestCase
  # Each actor must be able to commit independently on a separate connection.
  self.use_transactional_tests = false

  setup do
    @finance = User.create!(first_name: "Pat", last_name: "Sender", password: "password", roles: [ roles(:finance_admin) ])
    @holder = users(:sam)
    @site = campsites(:jtree_a).dup
    @site.update!(registered_by: @holder, registration_fee_cents: 5000, car_capacity: 0)
    @request = @holder.reimbursement_requests.create!(campsite: @site, campground: @site.campground, campsite_number: @site.site_number,
      arrival_date: @site.arrival_date, checkout_date: @site.checkout_date, fees_paid: "50",
      field_confirmations: ReimbursementRequest::REVIEW_FIELDS.index_with { @finance.id })
    @fields = { sender_id: @finance.id, method: "venmo", date: "2026-01-02", version: @site.reload.member_reimbursement_version }
    assert @fields[:version].present?
  end

  teardown do
    if @site&.persisted?
      ledger = @site.reload.campsite_reimbursement
      ledger&.attempts&.destroy_all
      ledger&.delete
      @request&.delete
      @site.delete
    end
    @finance&.destroy!
  end

  test "a simultaneous Finance recording and member report close the same reservation only once" do
    race do |index|
      if index.zero?
        payment_for(@holder).report_received!(**@fields)
      else
        payment_for(@finance).record_manual!(**@fields, notes: nil, reference: nil)
      end
    end
    assert @request.reload.paid?
    assert @site.reload.campsite_reimbursement.attempts.sole.succeeded?
    assert_nil @site.manual_reimbursement_version
    assert_nil @site.member_reimbursement_version
  end

  test "simultaneous reversals cannot both apply to one version" do
    original = payment_for(@holder).report_received!(**@fields)
    version = @site.reload.member_correction_version
    assert version.present?
    race { payment_for(@holder).retract_report!(version: version) }
    assert original.reload.retracted?
    assert @request.reload.pending?
    assert_not @site.reload.registration_reimbursed?
    assert_nil @site.member_correction_version
    assert @site.manual_reimbursement_version.present?
  end

  private

  def payment_for(actor)
    CampsiteReimbursementPayment.new(Campsite.find(@site.id), actor)
  end

  def race
    start = Queue.new
    writers = 2.times.map do |index|
      Thread.new do
        start.pop
        ActiveRecord::Base.connection_pool.with_connection do
          yield index
          :recorded
        rescue CampsiteReimbursementPayment::Unavailable
          :blocked
        end
      end
    end
    writers.size.times { start << true }
    assert_equal %i[blocked recorded], writers.map(&:value).sort
  ensure
    writers&.each(&:join)
  end
end
