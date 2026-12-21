require "vips"

class ArticleImage
  class LimitExceeded < StandardError; end

  def self.decode(file)
    return unless file.respond_to?(:read)
    raise LimitExceeded, "The file is over 8 MB. Compress it or choose a smaller file." if file.size > 8.megabytes

    bytes = file.read.b
    return unless bytes.start_with?("\x89PNG\r\n\x1a\n".b, "\xff\xd8\xff".b)

    image = Vips::Image.new_from_buffer(bytes, "", access: :sequential, fail_on: :warning)
    if image.width * image.height > 20_000_000
      raise LimitExceeded, "This file is within the 8 MB limit, but its resolution (#{image.width} × #{image.height} pixels) exceeds 20 megapixels. " \
        "Reduce the width or height in pixels. Compressing the file alone won’t lower the resolution."
    end

    image
  rescue Vips::Error
    nil
  end
end
