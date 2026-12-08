require "net/http"

# Copies a shared Google Photos album's cover from its link-preview (og:image) tag, the image chat apps show.
# Google doesn't document that tag, so a failed refresh keeps the last saved copy.
class AlbumCover < ApplicationRecord
  class FetchError < StandardError; end

  MAX_BYTES = 10.megabytes

  has_one_attached :image
  validates :album_url, presence: true, uniqueness: true

  def self.refresh(album_url)
    page = fetch(album_url) { |uri| TripReport.google_album?(uri.to_s) }
    source = Nokogiri::HTML(page).at_css("meta[property='og:image']")&.[]("content")
    raise FetchError, "Album page has no cover image" if source.blank?
    # Same uncropped 960px fit as the archive thumbnails the old site copied.
    source = source.sub(/=[\w-]+\z/, "") + "=w960-h960"
    cover = find_or_initialize_by(album_url: album_url)
    return cover if cover.source_url == source && cover.image.attached?

    jpeg = download_image(source) { |uri| uri.scheme == "https" && uri.host.to_s.end_with?(".googleusercontent.com") }
    store_image(cover, source, jpeg)
    cover
  rescue StandardError => error
    Rails.logger.warn("Album cover refresh failed for #{album_url}: #{error.class}: #{error.message}")
    nil
  end

  def self.google_photo?(url)
    return false if url.to_s.bytesize > 2048

    uri = URI.parse(url.to_s)
    photo_id(uri).present? || photo_image_url?(uri)
  rescue URI::Error
    false
  end

  # Reuse the cover cache for public photo URLs. The report snapshots choose the URL.
  def self.cache_photo(url)
    cover = find_by(album_url: url)
    return cover if cover&.image&.attached?

    uri = URI.parse(url)
    source = photo_image_url?(uri) ? url : shared_photo_source(url, photo_id(uri))
    jpeg = download_image(source) { |image_uri| photo_image_url?(image_uri) }
    cover ||= find_or_create_by!(album_url: url)
    cover.with_lock { store_image(cover, source, jpeg) unless cover.image.attached? }
    cover
  rescue FetchError, JSON::ParserError, URI::Error, Vips::Error, SocketError, SystemCallError,
    Timeout::Error, IOError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse => error
    Rails.logger.warn("Trip report cover image could not be read: #{error.class}")
    nil
  end

  def self.photo_id(uri)
    return unless TripReport.google_album?(uri.to_s) && uri.host.casecmp?("photos.google.com")

    uri.path[%r{\A/share/[a-zA-Z0-9_-]+/photo/([a-zA-Z0-9_-]+)/?\z}, 1]
  end

  def self.photo_image_url?(uri)
    uri.is_a?(URI::HTTPS) && uri.userinfo.nil? && uri.port == 443 &&
      uri.host.to_s.match?(/\Alh\d+\.googleusercontent\.com\z/i) && uri.path.present? && uri.path != "/"
  end

  def self.shared_photo_source(url, id)
    raise FetchError, "No Google Photos photo ID" if id.blank?

    page = fetch(url) { |uri| photo_id(uri) == id }
    # The individual photo page includes its own data alongside the album. Match
    # the chosen photo's ID so a different item can never become the cover.
    Nokogiri::HTML(page).css("script").each do |script|
      content = script.content
      next unless content.start_with?("AF_initDataCallback(") && content.include?(%("#{id}"))

      data = content[/\bdata:\s*(\[.*\]),\s*sideChannel:/m, 1]
      next unless data

      item = JSON.parse(data).first
      next unless item.is_a?(Array) && item[0] == id && item[1].is_a?(Array) && item[1][0].is_a?(String)

      return item[1][0].sub(/=[\w-]+\z/, "") + "=w960-h960"
    end
    raise FetchError, "Photo is missing from the public page"
  end

  def self.download_image(source, &allowed)
    data = fetch(source, &allowed)
    raise FetchError, "Cover is not a JPEG, PNG, or WebP image" unless
      %w[image/jpeg image/png image/webp].include?(Marcel::MimeType.for(StringIO.new(data)))

    # Re-encoding fully decodes the image and strips its metadata.
    image = Vips::Image.new_from_buffer(data, "", fail_on: :warning)
    raise FetchError, "Cover image is too large" if image.width * image.height > 40_000_000
    ImageProcessing::Vips.source(image).resize_to_limit(960, 960).convert("jpg").saver(strip: true).call
  end

  def self.store_image(cover, source, jpeg)
    cover.source_url = source
    cover.image.attach(io: jpeg, filename: "album-cover.jpg", content_type: "image/jpeg")
    cover.save!
  end

  private_class_method :photo_id, :photo_image_url?, :shared_photo_source, :download_image, :store_image

  # Checks every hop so a redirect can't point the server at another host.
  def self.fetch(url, &allowed)
    uri = URI(url)
    4.times do
      raise FetchError, "Blocked #{uri.host}" unless allowed.call(uri)
      status, location, body = get(uri)
      return body if status == 200
      raise FetchError, "HTTP #{status}" unless (300..399).cover?(status) && location.present?
      uri = URI.join(uri, location)
    end
    raise FetchError, "Too many redirects"
  end

  def self.get(uri)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) do |http|
      http.request_get(uri.request_uri) do |response|
        body = +""
        if response.code == "200"
          response.read_body { |chunk| raise FetchError, "Response too large" if (body << chunk).bytesize > MAX_BYTES }
        end
        return [ response.code.to_i, response["location"], body ]
      end
    end
  end
end
