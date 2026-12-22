require "zip"

class WaiverDocumentUpload
  MAX_SIZE = 10.megabytes
  ACCEPT = ".pdf,.doc,.docx".freeze

  def self.valid?(file)
    return false unless file.is_a?(ActionDispatch::Http::UploadedFile) && file.size.between?(1, MAX_SIZE)

    case File.extname(file.original_filename.to_s).downcase
    when ".pdf"
      Marcel::MimeType.for(file.tempfile) == "application/pdf"
    when ".doc"
      # Older Microsoft formats share a container. Check for the Word stream as well.
      %w[application/msword application/x-ole-storage].include?(Marcel::MimeType.for(file.tempfile)) &&
        File.binread(file.path).include?("WordDocument".encode("UTF-16LE").b)
    when ".docx"
      Zip::File.open(file.path) do |zip|
        zip.find_entry("[Content_Types].xml").present? && zip.find_entry("word/document.xml").present?
      end
    else
      false
    end
  rescue Zip::Error, EOFError
    false
  end
end
