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

  test "newly signed copies keep paragraphs together before the signature page" do
    release = "First\n" * 16 + "Last\n\nStart\n" + "Next\n" * 14 + "Finish"
    waiver = Waiver.new(user: users(:sam), waiver_version: @version, waiver_year: 2027,
      waiver_type: "annual_adult", waiver_text: release, waiver_acknowledgement_text: @version.acknowledgement)
    bytes = WaiverPdf.new(waiver: waiver, signature_png: WaiverSignatureData.new(SIGNATURE_DATA_URL).bytes).render
    pages = text_pages(bytes)
    assert_equal 3, pages.size
    assert_includes pages.first, "Last"
    assert_includes pages.second, "Start"
    assert_includes pages.second, "Finish"
    assert_equal "Signature", pages.last
  end

  private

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
