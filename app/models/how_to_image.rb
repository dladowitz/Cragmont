require "vips"

class HowToImage < ApplicationRecord
  belongs_to :how_to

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
end
