require "test_helper"
require "vips"

class HowToTransferTest < ActiveSupport::TestCase
  setup do
    @articles = [ 5, 4 ].map do |n|
      article = HowTo.new
      steps = n.times.map do |i|
        { text: "**Step** #{i}", upload: StringIO.new(Vips::Image.black(30, n + i).pngsave_buffer) }
      end
      article.save_content!(title: "Example #{n}", permissions: [ "Site Admin" ], steps: steps, version: 0)
      article.publish!(version: article.lock_version)
      article
    end
    @payload = HowToTransfer.pack(@articles)
  end

  test "new Super Admin and Site Admin remain distinct on transfer" do
    article = @articles.first
    article.update!(content: article.content.merge("permissions" => [ "Super Admin", "Site Admin" ]))
    payload = HowToTransfer.pack([ article ])
    article.destroy!
    id = HowToTransfer.import_one!(payload).sole.first
    assert_equal [ "Super Admin", "Site Admin" ], HowTo.find(id).content["permissions"]
    assert_equal id, HowToTransfer.import_one!(payload).sole.first
  end

  test "legacy role labels survive checksum verification, imports and retries" do
    documents = @articles.map { |article| HowToTransfer.snapshot(article) }
    documents.first["permissions"] = [ "Super admin" ]
    documents.last["permissions"] = [ "Super Admin" ]
    pack = lambda do |docs|
      data = JSON.generate(docs)
      "#{Digest::SHA256.hexdigest(data)} #{Base64.strict_encode64(data)}"
    end
    @articles.each(&:destroy!)
    imported = HowToTransfer.import!(pack.call(documents))
    assert_equal imported, HowToTransfer.import!(pack.call(documents))
    assert_equal [ imported.first ], HowToTransfer.import_one!(pack.call(documents.take(1)))
    assert_equal @payload, HowToTransfer.pack(HowTo.order(:id))
  end

  test "single article transfer remaps screenshots and preserves other articles on import and retry" do
    source, other = @articles
    source.update!(content: source.content.merge("permissions" => [ "Site Admin", "Finance admin" ]))
    original = HowToTransfer.pack([ source ])
    other_version = other.lock_version
    previous_images = source.images.ids
    source.destroy!
    public_article = HowTo.public_guides.create!(content: { "title" => source.content["title"] })
    result = HowToTransfer.import_one!(original)
    copy = HowTo.admin_guides.find(result.sole.first)
    assert copy.published?
    assert_equal [ [ copy.id, 5 ] ], result
    assert_empty previous_images & copy.images.ids
    assert_equal original, HowToTransfer.pack([ copy ])
    assert_equal other_version, other.reload.lock_version
    assert_not public_article.reload.published?
    version = copy.lock_version
    assert_no_difference [ "HowTo.count", "HowToImage.count" ] do
      assert_equal result, HowToTransfer.import_one!(original)
    end
    assert_equal version, copy.reload.lock_version
  end

  test "single article transfer refuses a pair, existing draft, duplicate title or changed content" do
    source = @articles.first
    original = HowToTransfer.pack([ source ])
    assert_raises(HowToTransfer::Conflict) { HowToTransfer.import_one!(@payload) }
    assert_raises(HowToTransfer::Conflict) { HowToTransfer.import_one!("invalid " + original.split.last) }
    source.update!(published: false)
    assert_raises(HowToTransfer::Conflict) { HowToTransfer.import_one!(original) }
    assert_not source.reload.published?
    source.update!(published: true)
    duplicate = HowTo.create!(content: { "title" => source.content["title"].upcase })
    assert_raises(HowToTransfer::Conflict) { HowToTransfer.import_one!(original) }
    duplicate.destroy!
    source.images.first.screenshot.attach(@articles.last.images.first.screenshot.blob)
    assert_raises(HowToTransfer::Conflict) { HowToTransfer.import_one!(original) }
    assert_equal 2, HowTo.count
  end

  test "single article transfer rolls back a failed final verification" do
    doc = HowToTransfer.snapshot(@articles.first).merge("title" => " Extra spaces ")
    data = JSON.generate([ doc ])
    payload = "#{Digest::SHA256.hexdigest(data)} #{Base64.strict_encode64(data)}"
    assert_no_difference [ "HowTo.count", "HowToImage.count" ] do
      assert_raises(HowToTransfer::Conflict) { HowToTransfer.import_one!(payload) }
    end
  end

  test "identical reruns are read only and imports remap all images" do
    ids = @articles.map(&:id)
    assert_equal ids, HowToTransfer.import!(@payload).map(&:first)
    @articles.each(&:destroy!)
    result = HowToTransfer.import!(@payload)
    assert_equal [ 5, 4 ], result.map(&:last)
    assert_empty ids & result.map(&:first)
    assert_equal result, HowToTransfer.import!(@payload)
    assert_equal 2, HowTo.count
    assert_equal 9, HowToImage.count
    assert_equal @payload, HowToTransfer.pack(HowTo.order(:id))
  end

  test "conflicts, damaged transfers and invalid second articles cannot leave partial copies" do
    @articles.last.update!(published: false)
    assert_raises(HowToTransfer::Conflict) { HowToTransfer.import!(@payload) }
    assert_not @articles.last.reload.published?
    @articles.last.update!(published: true)
    @articles.last.update!(content: @articles.last.content.merge("title" => ""))
    invalid = HowToTransfer.pack(@articles)
    @articles.each(&:destroy!)
    assert_raises(ActiveRecord::RecordInvalid) { HowToTransfer.import!(invalid) }
    assert_raises(HowToTransfer::Conflict) { HowToTransfer.import!("invalid " + @payload.split.last) }
    assert_equal 0, HowTo.count
    assert_equal 0, HowToImage.count
  end
end
