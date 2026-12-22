require "csv"
require "zip"

class WaiverBackup
  # Rubyzip needs a seekable output. Keep the ZIP off the Ruby heap and clean it
  # up when streaming finishes, including when the client hangs up.
  def each
    Tempfile.create([ "cragmont-waivers", ".zip" ], binmode: true) do |file|
      Zip::OutputStream.open(file.path) do |zip|
        write_signed_copies(zip)
        WaiverVersion.published.newest.includes(supporting_documents: { file_attachment: :blob }).each { |version| write_version(zip, version) }
      end
      file.rewind
      while (chunk = file.read(64.kilobytes))
        yield chunk
      end
    end
  end

  private

  def write_signed_copies(zip)
    counts = Hash.new(0)
    index = CSV.generate do |csv|
      csv << %w[record_id signer email signed_at waiver_year version type pdf_filename status]
      ordered_copies.each do |waiver|
        path = write_pdf(zip, waiver, counts)
        csv << [ waiver.id, safe_cell(waiver.waiver_signer_name), safe_cell(waiver.signer_email),
          waiver.waiver_signed_at.iso8601, waiver.waiver_year, waiver.version_label,
          waiver.display_type, path, path ? "included" : "missing PDF" ]
      end
    end
    zip.put_next_entry("index.csv")
    zip.write(index)
  end

  def ordered_copies
    # Sort the directory entries themselves without loading waiver text or PDF bytes.
    Waiver.signed.select(:id, :waiver_year, :waiver_signer_name, :signer_email, :waiver_signed_at, :waiver_version_id)
      .includes(:waiver_version).with_attached_document.sort_by do |waiver|
        name = signer_name(waiver).downcase(:fold)
        [ waiver.waiver_year, ActiveSupport::Inflector.transliterate(name), name, waiver.waiver_signed_at, waiver.id ]
      end
  end

  def signer_name(waiver)
    name = waiver.waiver_signer_name.to_s.unicode_normalize.gsub(/[^\p{L}\p{M}\p{N}’'-]+/, " ").strip
    name.presence&.truncate_bytes(200, omission: "") || "Unknown signer"
  end

  def write_pdf(zip, waiver, counts)
    return unless waiver.document.attached?

    date = PacificTime.date(waiver.waiver_signed_at).strftime("%m-%d")
    base = "signed/#{waiver.waiver_year}/#{signer_name(waiver)} - #{date}"
    # Preserve repeat signatures and names that collide on case-insensitive disks.
    key = base.downcase(:fold)
    number = counts[key] + 1
    suffix = number > 1 ? " (#{number})" : ""
    path = write_attachment(zip, waiver.document, "#{base}#{suffix}.pdf")
    counts[key] = number if path
    path
  end

  def write_attachment(zip, attachment, path)
    # Download and check the stored blob before opening a ZIP entry.
    attachment.open do |source|
      entry = Zip::Entry.new("", path)
      entry.gp_flags |= Zip::Entry::EFS # Mark filenames as UTF-8 for archive readers.
      zip.put_next_entry(entry)
      while (chunk = source.read(64.kilobytes))
        zip.write(chunk)
      end
    end
    path
  rescue ActiveStorage::FileNotFoundError, ActiveStorage::IntegrityError
    nil
  end

  def write_version(zip, version)
    directory = "versions/#{version.number}"
    documents = version.supporting_documents.map do |document|
      file = document.file
      filename = "#{document.id}-#{file.filename}"
      path = write_attachment(zip, file, "#{directory}/supporting_documents/#{filename}")
      { document: document, filename: filename, included: path.present? }
    end
    zip.put_next_entry("#{directory}/Waiver #{version.number}.pdf")
    zip.write(WaiverVersionPdf.new(version, documents).render)
  end

  def safe_cell(value)
    value.to_s.match?(/\A(?:[[:space:]]*[=+\-@]|[\t\r\n])/) ? "'#{value}" : value
  end
end
