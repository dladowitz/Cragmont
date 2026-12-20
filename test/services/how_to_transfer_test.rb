require "test_helper"
require "vips"

class HowToTransferTest < ActiveSupport::TestCase
  setup do
    @articles = [ 5, 4 ].map do |n|
      article = HowTo.new
      steps = n.times.map do |i|
        { text: "**Step** #{i}", upload: StringIO.new(Vips::Image.black(30, n + i).pngsave_buffer) }
      end
      article.save_content!(title: "Example #{n}", permissions: [ "Super admin" ], steps: steps, version: 0)
      article.publish!(version: article.lock_version)
      article
    end
    @payload = HowToTransfer.pack(@articles)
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
