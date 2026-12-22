# Admin-only record for the backup. Participant PDFs never include internal notes.
class WaiverVersionPdf
  def initialize(version, documents)
    @version = version
    @documents = documents
  end

  def render
    pdf = Prawn::Document.new(page_size: "LETTER", margin: 54, info: { Title: "Cragmont waiver #{@version.number}" })
    pdf.fill_color "17483E"
    pdf.text "CRAGMONT CLIMBING CLUB", size: 10, style: :bold, character_spacing: 1
    pdf.move_down 6
    pdf.text "Waiver #{@version.number}", size: 24, style: :bold
    pdf.move_down 10
    pdf.stroke_color "91ABA4"
    pdf.stroke_horizontal_rule
    details(pdf)
    pdf.start_new_page
    WaiverPdf.for_version(@version).render_archive_sections(pdf)
    pdf.number_pages "Cragmont Climbing Club   /   Waiver #{@version.number}", at: [ 0, -20 ], size: 9, color: "516760"
    pdf.number_pages "Page <page> of <total>", at: [ 0, -20 ], width: pdf.bounds.width, align: :right, size: 9, color: "516760"
    pdf.render
  end

  private

  def details(pdf)
    date = PacificTime.timestamp(@version.published_at)
    if @version.original?
      field(pdf, "Imported", "#{date} · Original publication details unknown")
    else
      field(pdf, "Published", "#{date} by #{person(@version.publisher_name, @version.publisher_id)}")
    end
    field(pdf, "Reason for update", @version.description)
    field(pdf, "Primary authors", credits(@version.authors, @version.author_snapshots))
    field(pdf, "People who helped write or review", credits(@version.reviewers, @version.reviewer_snapshots))
    contacts = @version.lawyer_contacts.map do |contact|
      contact.values_at(*WaiverVersion::LAWYER_FIELDS).compact_blank.join(" · ")
    end
    field(pdf, "Lawyers involved", [ @version.lawyers, *contacts ].compact_blank.join("\n"))
    field(pdf, "Approximate legal cost", ActiveSupport::NumberHelper.number_to_currency(@version.legal_cost))
    @documents.each do |entry|
      document = entry.fetch(:document)
      uploader = person(document.uploader_name.presence || "Uploader unknown", document.uploader_id)
      status = entry.fetch(:included) ? "Included" : "Missing file"
      field(pdf, "Supporting document", "#{entry.fetch(:filename)} · #{status}\n#{uploader} · #{PacificTime.timestamp(document.created_at)}")
    end
  end

  def credits(notes, snapshots)
    names = snapshots.map { |snapshot| person(snapshot["name"], snapshot["id"]) }
    [ notes, *names ].compact_blank.join("\n")
  end

  def person(name, id)
    id ? "#{name} (user ##{id})" : name
  end

  def field(pdf, label, value)
    return if value.blank?

    # Only admin notes can contain characters outside the built-in font.
    text = value.encode("Windows-1252") { |char| "U+%04X" % char.ord }.encode("UTF-8")
    height = 32 + pdf.height_of(text, size: 11, leading: 3)
    pdf.start_new_page if pdf.cursor < [ height, pdf.bounds.height ].min
    pdf.move_down 14
    pdf.fill_color "17483E"
    pdf.text label, size: 11, style: :bold
    pdf.move_down 3
    pdf.fill_color "1F2933"
    pdf.text text, size: 11, leading: 3
  end
end
