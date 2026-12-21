require "vips"

class HowToImage < ApplicationRecord
  class StorageError < StandardError; end

  belongs_to :how_to

  # An upload may have finished since the editor loaded this row. Serialize
  # deletion with store_verified! and let Active Storage purge the current file.
  before_destroy do
    self.class.where(id: id).lock.pick(:id)
    association(:screenshot_attachment).reset
  end
  has_one_attached :screenshot

  validate { errors.add(:png, :blank) unless png.present? || screenshot.attached? }

  # Keep the article transaction independent of storage availability. Only
  # newly created rows enqueue this job. The legacy backfill retains its PNG.
  after_create_commit -> { StoreHowToImageJob.perform_later(id) }

  def self.encode(file)
    return unless file.respond_to?(:read)
    return if file.size > 8.megabytes

    bytes = file.read.b
    return unless bytes.start_with?("\x89PNG\r\n\x1a\n".b, "\xff\xd8\xff".b)

    image = Vips::Image.new_from_buffer(bytes, "", access: :sequential, fail_on: :warning)
    return if image.width * image.height > 20_000_000

    image.pngsave_buffer(strip: true)
  rescue Vips::Error
    nil
  end

  def image_bytes
    return read_file(screenshot.blob) if screenshot.attached?

    original_bytes || raise(StorageError)
  rescue StorageError
    original_bytes || raise
  end

  def store_verified!(retain_original: true)
    with_lock(requires_new: true) do
      if screenshot.attached?
        bytes = read_file(screenshot.blob)
        raise StorageError if png && bytes != png
      else
        raise StorageError unless png.present?

        blob = upload_verified!
        self.screenshot = blob
        save!
      end

      update!(png: nil) if !retain_original && png
    end
  end

  private

  def original_bytes
    has_attribute?(:png) ? png : self.class.where(id: id).pick(:png)
  end

  def read_file(blob)
    blob.open { |file| file.binmode.read }
  rescue StandardError
    # Storage exceptions can contain request details. Never log the raw error.
    raise StorageError, "Screenshot could not be verified", cause: nil
  end

  def upload_verified!
    # Staging and production share a bucket. Use a fresh, environment-specific
    # key for each file, including copies made for new drafts.
    key = "how-to/#{Rails.env}/#{SecureRandom.uuid}"
    service = ActiveStorage::Blob.service
    self.class.current_transaction.after_rollback do
      service.delete(key)
    rescue StandardError
      Rails.logger.warn("Could not remove an uncommitted how-to screenshot")
    end
    blob = ActiveStorage::Blob.create_and_upload!(
      key: key, io: StringIO.new(png),
      filename: "screenshot.png", content_type: "image/png", identify: false
    )
    raise StorageError unless read_file(blob) == png

    blob
  rescue StandardError
    raise StorageError, "Screenshot upload failed", cause: nil
  end
end
