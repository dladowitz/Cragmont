class ResourceImages
  PREFIX = "resource-images/#{Rails.env}/".freeze
  REFERENCE = /!\[\]\((image-[0-9a-f]{16})\)/
  MAX_IMAGES = 20

  def self.upload(file, user)
    image = ArticleImage.decode(file)
    return unless image

    image = image.autorot
    image = image.thumbnail_image(1920, height: 1920, size: :down) if [ image.width, image.height ].max > 1920
    bytes = image.webpsave_buffer(Q: 82, strip: true)
    reference = "image-#{SecureRandom.hex(8)}"
    blob = ActiveStorage::Blob.create_and_upload!(
      key: PREFIX + reference, io: StringIO.new(bytes), filename: "article.webp",
      content_type: "image/webp", identify: false, metadata: { uploader_id: user.id }
    )
    PurgeUnusedResourceImageJob.set(wait: 1.day).perform_later(blob.id)
    reference
  rescue Vips::Error
    nil
  end

  def initialize(resource, user, body)
    @resource = resource
    @user = user
    @references = body.to_s.scan(REFERENCE).flatten.uniq
  end

  # A draft can use its own saved images and the editor's unclaimed uploads.
  def available
    return {} if @references.empty?

    keys = @references.first(MAX_IMAGES).map { |ref| PREFIX + ref }
    saved = @resource.images.blobs.where(key: keys).to_a
    drafts = if @user
      ActiveStorage::Blob.unattached.where(key: keys).select { |blob| blob.metadata["uploader_id"] == @user.id }
    else
      []
    end
    (saved + drafts).index_by { |blob| blob.key.delete_prefix(PREFIX) }
  end

  def save
    if @references.size > MAX_IMAGES
      @resource.errors.add(:body, "can include up to #{MAX_IMAGES} images.")
      return false
    end

    images = available
    if images.size != @references.size
      @resource.errors.add(:body, "has an unavailable image. Remove it or upload it again.")
      return false
    end

    @resource.images = images.values if images.any? || @resource.images.attached?
    @resource.save
  end
end
