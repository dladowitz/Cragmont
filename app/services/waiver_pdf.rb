require "stringio"

class WaiverPdf
  PACIFIC_TIME_ZONE = ActiveSupport::TimeZone["Pacific Time (US & Canada)"]

  def self.preview(version)
    waiver = Waiver.new(waiver_version: version, waiver_text: version.release,
      waiver_acknowledgement_text: version.acknowledgement)
    new(waiver: waiver, signature_png: nil).render
  end

  def initialize(waiver:, signature_png:)
    @waiver = waiver
    @signature_png = signature_png
  end

  def render
    Prawn::Document.new(page_size: "LETTER", margin: 54) do |pdf|
      pdf.text "Cragmont Climbing Trip Waiver", size: 22, style: :bold
      pdf.move_down 18

      detail(pdf, "Waiver version", @waiver.version_label)
      if @signature_png.nil?
        pdf.text "Preview only · Unsigned", style: :bold
        divider(pdf)
        render_acknowledgement_text(pdf)
        divider(pdf)
        render_waiver_text(pdf)
        next
      end

      detail(pdf, "Participant", user.full_name)
      detail(pdf, "Email", user.email.presence || "None")
      detail(pdf, "Waiver year", @waiver.waiver_year)
      detail(pdf, "Waiver type", @waiver.display_type)
      render_trip_details(pdf)
      render_minors(pdf)
      divider(pdf)
      detail(pdf, "Plain Text Acknowledged at", formatted_metadata_time(@waiver.waiver_acknowledged_at))
      detail(pdf, "Acknowledgement digest", @waiver.waiver_acknowledgement_text_digest)

      pdf.move_down 18
      render_acknowledgement_text(pdf)
      pdf.move_down 8
      render_waiver_metadata(pdf)
      pdf.move_down 18
      render_waiver_text(pdf)

      pdf.start_new_page
      pdf.text "Signature", size: 14, style: :bold
      pdf.move_down 8
      pdf.bounding_box([ 0, pdf.cursor ], width: 300, height: 110) do
        pdf.stroke_bounds
        pdf.image StringIO.new(@signature_png), fit: [ 280, 90 ], position: :center, vposition: :center
      end
    end.render
  end

  private

  def user
    @waiver.user
  end

  def signup
    @waiver.campsite_signup
  end

  def trip
    @waiver.trip || signup&.trip
  end

  def campsite
    signup&.campsite
  end

  def includes_minors?
    minors.any?
  end

  def minors
    @minors ||= begin
      direct_minors = @waiver.waiver_minors.to_a
      direct_minors.presence || signup&.campsite_signup_minors&.to_a || []
    end
  end

  def detail(pdf, label, value)
    pdf.text "#{label}: #{value}", size: 11
  end

  def render_trip_details(pdf)
    return if trip.blank?

    detail(pdf, "Trip", trip.name)
    detail(pdf, "Trip dates", "#{trip.start_date.to_fs(:long)} to #{trip.end_date.to_fs(:long)}")
    return if campsite.blank?

    detail(pdf, "Campsite", "#{campsite.campground.name} site #{campsite.site_number}")
    detail(pdf, "Campsite dates", "#{campsite.arrival_date.to_fs(:long)} to #{campsite.checkout_date.to_fs(:long)}")
  end

  def formatted_metadata_time(value)
    return "None" if value.blank?

    value.in_time_zone(PACIFIC_TIME_ZONE).strftime("%B %-d, %Y %-I:%M %p %Z")
  end

  def divider(pdf)
    pdf.move_down 10
    pdf.stroke_horizontal_rule
    pdf.move_down 10
  end

  def render_acknowledgement_text(pdf)
    pdf.fill_color "1f2933"
    title = paragraph("Plain-Language Acknowledgement", size: 14, bold: true, heading: true, gap: 8)
    body = if markdown?
      markdown_paragraphs(pdf, @waiver.waiver_acknowledgement_text)
    else
      acknowledgement_blocks.map { |text| paragraph(text, size: 11, leading: 4, gap: 8) }
    end
    render_paragraphs(pdf, [ title, *body ])
  end

  def render_minors(pdf)
    return unless includes_minors?

    pdf.move_down 10
    pdf.text "Minors covered by this waiver", size: 12, style: :bold
    minors.each do |minor|
      detail(pdf, "Name", minor.full_name)
      detail(pdf, "Age", minor.age)
      detail(pdf, "Relationship", minor.relationship.to_s.downcase)
      pdf.move_down 6
    end
  end

  def render_waiver_metadata(pdf)
    pdf.fill_color "000000"
    divider(pdf)
    detail(pdf, "Waiver Signed at", formatted_metadata_time(@waiver.waiver_signed_at))
    detail(pdf, "Signature digest", @waiver.waiver_signature_digest)
    detail(pdf, "Waiver digest", @waiver.waiver_text_digest)
  end

  def markdown?
    @waiver.waiver_version.present? && !@waiver.waiver_version.original?
  end

  def render_waiver_text(pdf)
    pdf.fill_color "40512b"
    body = if markdown?
      markdown_paragraphs(pdf, @waiver.waiver_text)
    else
      waiver_blocks.each_with_index.map do |text, index|
        if TripSignupWaiver.title_block?(index, includes_minors: includes_minors?)
          paragraph(text, size: 22, bold: true, align: :center, heading: true)
        elsif TripSignupWaiver.warning_block?(index, includes_minors: includes_minors?)
          paragraph(text, size: 12, align: :center)
        elsif TripSignupWaiver.summary_heading_block?(index, includes_minors: includes_minors?)
          paragraph(text, size: 16, bold: true, align: :center, heading: true)
        else
          paragraph(text, size: 10.5, leading: 5)
        end
      end
    end
    render_paragraphs(pdf, body)
    pdf.fill_color "000000"
  end

  def paragraph(text, bold: false, heading: false, gap: 14, **options)
    { runs: [ { text: text, styles: bold ? [ :bold ] : [] } ], options: options, heading: heading, gap: gap }
  end

  def markdown_paragraphs(pdf, source)
    options = { size: 11, leading: 4 }
    blank_line = pdf.height_of("M", **options)
    WaiverMarkdown.new(source).pdf_paragraphs.map do |block|
      block.merge(options: options, gap: block[:compact] ? 0 : blank_line)
    end
  end

  def render_paragraphs(pdf, blocks)
    heights = blocks.map { |block| pdf.height_of_formatted(block[:runs], **block[:options]) }
    # Keep headings with the following paragraph when the group fits on one page.
    (blocks.length - 2).downto(0) do |index|
      next unless blocks[index][:heading]

      group = heights[index] + blocks[index][:gap] + heights[index + 1]
      heights[index] = group if group <= pdf.bounds.height
    end

    gap = 0
    blocks.each_with_index do |block, index|
      # Prawn flows paragraphs longer than a whole page without dropping text.
      if gap + heights[index] > pdf.cursor && heights[index] <= pdf.bounds.height
        pdf.start_new_page
      else
        pdf.move_down(gap)
      end
      pdf.formatted_text(block[:runs], **block[:options])
      gap = block[:gap]
    end
  end

  def acknowledgement_blocks
    text = @waiver.waiver_acknowledgement_text.presence || TripSignupWaiver.acknowledgement_text(includes_minors: includes_minors?)
    TripSignupWaiver.blocks_from(text)
  end

  def waiver_blocks
    text = @waiver.waiver_text.presence || TripSignupWaiver.text(includes_minors: includes_minors?)
    TripSignupWaiver.blocks_from(text)
  end
end
