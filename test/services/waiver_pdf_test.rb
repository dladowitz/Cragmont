require "test_helper"

class WaiverPdfTest < ActiveSupport::TestCase
  setup do
    @version = waiver_versions(:upcoming)
    @version.acknowledgement = "Acknowledged."
  end

  test "headings and formatted paragraphs that fit together start together on the next page" do
    @version.release = "First\n" * 25 + "Last\n\n## Heading\n\n**Start**\n" + "Line\n" * 9 + "*Finish*"
    preview = WaiverPdf.preview(@version)
    pages = text_pages(preview)
    assert_equal 2, pages.size
    assert_includes pages.first, "Last"
    assert_not_includes pages.first, "Heading"
    assert_includes pages.second, "HeadingStart"
    assert_includes pages.second, "Finish"
    assert_includes preview, "/Helvetica-Oblique"
  end

  test "ending close to a page boundary never adds a blank page" do
    (29..33).each do |lines|
      @version.release = "Line\n" * lines + "End\n\n"
      pages = text_pages(WaiverPdf.preview(@version))
      assert_equal lines, pages.join.scan("Line").size
      assert_includes pages.last, "End"
    end
  end

  test "a paragraph longer than a page flows completely and list items retain their numbers" do
    @version.release = "Opening\n" + "Ridge\n" * 95 + "Ending\n\n3. One\n4. Two"
    pages = text_pages(WaiverPdf.preview(@version))
    assert_operator pages.size, :>=, 3
    assert_equal 95, pages.join.scan("Ridge").size
    assert_includes pages.first, "Opening"
    assert_includes pages.last, "Ending3. One4. Two"
  end

  test "camping waivers show trip details without campsite information" do
    signup = create_campsite_signup!(campsite: campsites(:yosemite_a), user: users(:sam))
    attach_test_waiver_to(signup)
    assert_not_includes signup.waiver.document.filename.to_s, "annual-adult"

    [ signup.waiver.document, signup.waiver_document ].each do |document|
      pages = text_pages(document.download)
      assert_includes pages.first, "Trip: Yosemite Valley Spring"
      assert_includes pages.first, "Trip dates: June 12, 2026 to June 15, 2026"
      assert_not_includes pages.first, "Campsite:"
      assert_not_includes pages.first, "Campsite dates:"
      assert_not_includes pages.first, "Upper Pines"
      assert_includes pages.second, "Waiver Signed at"
      assert_includes pages.second, "Liability Release"
    end
  end

  test "signed copies start the release with its own timestamp and digests" do
    @version.release = "# Legal release\n\nRelease terms."
    [ waiver_versions(:original), @version ].each do |version|
      pages = signed_pages(version)
      assert_includes pages.first, "Waiver year: 2027"
      assert_not_includes pages.first, "Waiver type"
      assert_not_includes pages.first, "Annual adult"
      assert_includes pages.first, "Plain Text Acknowledged at"
      assert_includes pages.first, "Acknowledgement digest"
      assert_includes pages.first, "Plain-Language Acknowledgement"
      [ "Waiver Signed at", "Signature digest", "Waiver digest" ].each do |label|
        assert_not_includes pages.first, label
        assert_includes pages.second, label
      end
      opening = version.original? ? "Liability Release" : "Legal release"
      assert_operator pages.second.index("Waiver digest"), :<, pages.second.index(opening)
      assert_equal "Signature", pages.last
    end
  end

  test "newly signed copies keep paragraphs together before the signature page" do
    @version.release = "First\n" * 23 + "Last\n\nStart\n" + "Next\n" * 14 + "Finish"
    pages = signed_pages(@version)
    assert_equal 4, pages.size
    assert_includes pages.second, "Last"
    assert_includes pages.third, "Start"
    assert_includes pages.third, "Finish"
    assert_equal "Signature", pages.last
  end

  test "a long opening paragraph never leaves the signature details on a page alone" do
    @version.release = "Opening\n" + "Line\n" * 37 + "Ending"
    pages = signed_pages(@version)
    assert_includes pages.second, "Waiver Signed at"
    assert_includes pages.second, "Opening"
    assert_includes pages.third, "Ending"
    assert_equal 37, pages.join.scan("Line").size
  end

  private

  def signed_pages(version)
    signature = WaiverSignatureData.new(SIGNATURE_DATA_URL)
    waiver = Waiver.new(user: users(:sam), waiver_version: version, waiver_year: 2027,
      waiver_type: "annual_adult", waiver_text: version.release, waiver_acknowledgement_text: version.acknowledgement,
      waiver_acknowledged_at: 1.minute.ago, waiver_signed_at: Time.current, waiver_signature_digest: signature.digest,
      waiver_text_digest: Digest::SHA256.hexdigest(version.release),
      waiver_acknowledgement_text_digest: Digest::SHA256.hexdigest(version.acknowledgement))
    text_pages(WaiverPdf.new(waiver: waiver, signature_png: signature.bytes).render)
  end

  def text_pages(pdf)
    # Prawn emits each page as a separate stream with hex-encoded text runs.
    pages = pdf.scan(/\bstream\n(.*?)\nendstream/m).flatten.filter_map do |stream|
      next unless stream.start_with?("q\n")

      stream.scan(/<([a-f0-9]+)>/i).flatten.map { |hex| [ hex ].pack("H*") }.join
    end
    assert_equal pdf.scan(%r{/Type /Page\b}).size, pages.size
    assert pages.all?(&:present?)
    pages
  end
end
