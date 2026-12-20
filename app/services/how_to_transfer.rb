require "base64"
require "digest"

# Initial two-article rollout only. A repeated run must match the complete
# saved set, including every image byte. Never merge or replace existing data.
class HowToTransfer
  class Conflict < StandardError; end
  STEP_COUNTS = [ 5, 4 ].freeze

  def self.snapshot(article)
    raise Conflict if article.public_guide? || !article.published? || !article.valid?

    steps = article.content.fetch("steps")
    raise Conflict unless steps.map { |s| s.fetch("image_id") }.uniq.size == steps.size && article.images.count == steps.size

    article.content.sort.to_h.merge("steps" => steps.map do |step|
      image = article.images.find(step.fetch("image_id"))
      { "text" => step.fetch("text"), "png" => Base64.strict_encode64(image.png) }
    end)
  end

  def self.pack(records)
    data = JSON.generate(records.map { |record| snapshot(record) })
    "#{Digest::SHA256.hexdigest(data)} #{Base64.strict_encode64(data)}"
  end

  def self.import!(line)
    checksum, encoded = line.split(" ", 2)
    data = Base64.strict_decode64(encoded)
    raise Conflict unless checksum == Digest::SHA256.hexdigest(data)

    documents = JSON.parse(data)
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
  end
  private_class_method :insert!
end
