require "base64"
require "digest"

# Private, insert-only transfers. An exact retry must match every image byte.
class HowToTransfer
  class Conflict < StandardError; end
  STEP_COUNTS = [ 5, 4 ].freeze

  def self.snapshot(article)
    raise Conflict if article.mobile_version? || article.public_guide? || !article.published? || !article.valid?

    steps = article.content.fetch("steps")
    raise Conflict unless steps.map { |s| s.fetch("image_id") }.uniq.size == steps.size && article.images.count == steps.size

    article.content.sort.to_h.merge("steps" => steps.map do |step|
      png = article.image_bytes(step.fetch("image_id"))
      { "text" => step.fetch("text"), "png" => Base64.strict_encode64(png) }
    end)
  end

  def self.pack(records)
    documents = records.map { |record| snapshot(record) }
    # Original exports used Super Admin as the name of today's Site Admin.
    if documents.any? { |doc| doc.fetch("permissions").include?("Super Admin") }
      documents = { "version" => 2, "articles" => documents }
    end
    data = JSON.generate(documents)
    "#{Digest::SHA256.hexdigest(data)} #{Base64.strict_encode64(data)}"
  end

  def self.import_one!(line)
    documents = unpack(line)
    raise Conflict unless documents.is_a?(Array) && documents.size == 1

    doc = documents.first
    title = doc.fetch("title")
    raise Conflict unless title.is_a?(String) && title.present? && doc.fetch("steps").any?

    HowTo.transaction do
      HowTo.connection.execute("LOCK TABLE how_tos IN SHARE ROW EXCLUSIVE MODE")
      matches = HowTo.admin_guides.where("LOWER(TRIM(content->>'title')) = LOWER(TRIM(?))", title).limit(2).to_a
      raise Conflict if matches.size > 1

      article = matches.first || insert!(doc)
      raise Conflict unless snapshot(article.reload) == doc

      [ [ article.id, article.images.count ] ]
    end
  end

  # Original two-article rollout only.
  def self.import!(line)
    documents = unpack(line)
    raise Conflict unless documents.map { |doc| doc.fetch("steps").size } == STEP_COUNTS
    raise Conflict unless documents.pluck("title").uniq.size == 2

    HowTo.transaction do
      HowTo.connection.execute("LOCK TABLE how_tos IN SHARE ROW EXCLUSIVE MODE")
      raise Conflict unless [ 0, 2 ].include?(HowTo.admin_guides.count)

      create = HowTo.admin_guides.none?
      documents.map do |doc|
        article = create ? insert!(doc) : HowTo.admin_guides.where("content->>'title' = ?", doc.fetch("title")).sole
        raise Conflict unless snapshot(article.reload) == doc

        [ article.id, article.images.count ]
      end
    end
  end

  def self.unpack(line)
    checksum, encoded = line.split(" ", 2)
    data = Base64.strict_decode64(encoded)
    raise Conflict unless checksum == Digest::SHA256.hexdigest(data)

    documents = JSON.parse(data)
    legacy = documents.is_a?(Array)
    unless legacy
      raise Conflict unless documents.is_a?(Hash) && documents["version"] == 2

      documents = documents["articles"]
    end
    raise Conflict unless documents.is_a?(Array)

    documents.each do |document|
      raise Conflict unless document.is_a?(Hash) && document["permissions"].is_a?(Array)

      document["permissions"] = HowTo.canonical_permissions(document["permissions"], legacy: legacy)
    end
  end
  private_class_method :unpack

  def self.insert!(doc)
    steps = doc.fetch("steps").map do |step|
      png = Base64.strict_decode64(step.fetch("png"))
      raise Conflict unless HowToImage.encode(StringIO.new(png))

      { text: step.fetch("text"), png: png }
    end
    article = HowTo.new
    article.save_content!(title: doc.fetch("title"), permissions: doc.fetch("permissions"), steps: steps, version: 0)
    content = article.content.deep_dup
    steps.each_with_index do |step, i|
      content["steps"][i]["image_id"] = article.images.create!(png: step.fetch(:png)).id
    end
    article.update!(content: content, published: true)
    article
  rescue ArticleImage::LimitExceeded
    raise Conflict
  end
  private_class_method :insert!
end
