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
    index = CSV.generate do |csv|
      csv << %w[record_id signer email signed_at waiver_year version type pdf_filename status]
      Waiver.signed.includes(:waiver_version).with_attached_document.find_each(batch_size: 100) do |waiver|
        path = write_pdf(zip, waiver)
        csv << [ waiver.id, safe_cell(waiver.waiver_signer_name), safe_cell(waiver.signer_email),
          waiver.waiver_signed_at.iso8601, waiver.waiver_year, waiver.version_label,
          waiver.display_type, path, path ? "included" : "missing PDF" ]
      end
    end
    zip.put_next_entry("index.csv")
    zip.write(index)
  end

  def write_pdf(zip, waiver)
    return unless waiver.document.attached?

    path = "signed/#{waiver.waiver_year}/#{waiver.waiver_signed_at.to_date}-#{waiver.id}.pdf"
    write_attachment(zip, waiver.document, path)
  end

  def write_attachment(zip, attachment, path)
    # Download and check the stored blob before opening a ZIP entry.
    attachment.open do |source|
      zip.put_next_entry(path)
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
    %w[acknowledgement release].each do |section|
      zip.put_next_entry("#{directory}/#{section}.md")
      zip.write(version[section])
    end
    metadata = version.attributes.slice("description", "authors", "lawyers", "lawyer_contacts", "reviewers",
      "author_snapshots", "reviewer_snapshots", "legal_cost", "publisher_name", "publisher_id", "published_at")
    metadata["version"] = version.number
    metadata["supporting_documents"] = version.supporting_documents.map do |document|
      file = document.file
      path = write_attachment(zip, file, "#{directory}/supporting_documents/#{document.id}-#{file.filename}")
      { filename: file.filename.to_s, path: path, status: path ? "included" : "missing file",
        uploader_id: document.uploader_id, uploader_name: document.uploader_name, uploaded_at: document.created_at.iso8601 }
    end
    if version.original?
      metadata["imported_at"] = metadata["published_at"]
      metadata["published_at"] = metadata["publisher_name"] = nil
    end
    zip.put_next_entry("#{directory}/metadata.json")
    zip.write(JSON.pretty_generate(metadata.as_json))
  end

  def safe_cell(value)
    value.to_s.match?(/\A(?:[[:space:]]*[=+\-@]|[\t\r\n])/) ? "'#{value}" : value
  end
end
