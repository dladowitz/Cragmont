require "test_helper"

class HowToImageTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @article = HowTo.new
    bytes = file_fixture("how_tos/site.png").binread
    @article.save_content!(title: "Example", permissions: [ "Site Admin" ], version: 0,
      steps: [ { text: "First" } ])
    @article.publish!(version: @article.lock_version)
    # Legacy database screenshots still need to support the backfill.
    @image = @article.images.create!(png: bytes)
    @article.save_content!(title: "Example", permissions: [ "Site Admin" ], version: @article.lock_version,
      steps: [ { text: "First", image_id: @image.id } ])
    @png = @image.png
  end

  test "new uploads stay readable until verified and retries never duplicate blobs" do
    assert_enqueued_with(job: StoreHowToImageJob, args: [ @image.id ])
    assert_equal @png, @article.image_bytes(@image.id)
    StoreHowToImageJob.perform_now(@image.id)
    assert_nil @image.reload.png
    assert_equal @png, @article.image_bytes(@image.id)
    assert_equal "image/png", @image.screenshot.content_type
    assert @image.screenshot.key.start_with?("how-to/test/")
    assert_no_difference "ActiveStorage::Blob.count" do
      StoreHowToImageJob.perform_now(@image.id)
    end
  end

  test "backfill is repeatable, verifies existing files, and keeps the original on storage failure" do
    @image.store_verified!
    assert_equal @png, @image.reload.png
    assert_no_difference "ActiveStorage::Blob.count" do
      @image.store_verified!
    end
    @image.screenshot.blob.delete
    assert_equal @png, @article.image_bytes(@image.id)
    assert_raises(HowToImage::StorageError) { @image.store_verified! }
    assert_equal @png, @image.reload.png
  end

  test "failed verification rolls back the upload and leaves the source available for retry" do
    uploaded = nil
    @image.define_singleton_method(:read_file) do |blob|
      uploaded = blob.key
      "different"
    end
    assert_no_difference "ActiveStorage::Blob.count" do
      assert_raises(HowToImage::StorageError) { @image.store_verified!(retain_original: false) }
    end
    assert uploaded
    assert_not ActiveStorage::Blob.service.exist?(uploaded)
    assert_not @image.reload.screenshot.attached?
    assert_equal @png, @article.image_bytes(@image.id)
  end

  test "a mismatched file cannot replace the original" do
    @image.screenshot.attach(ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new(file_fixture("how_tos/no.png").binread), filename: "other.png"))
    assert_raises(HowToImage::StorageError) { @image.store_verified!(retain_original: false) }
    assert_equal @png, @image.reload.png
  end

  test "attached screenshots work with transfers, PDFs, duplication and removal" do
    packed = HowToTransfer.pack([ @article ])
    StoreHowToImageJob.perform_now(@image.id)
    assert_equal packed, HowToTransfer.pack([ @article ])
    assert_includes HowToPdf.new(@article).render, "/Subtype /Image"
    copy = @article.duplicate_as_draft!
    duplicate = copy.images.sole
    StoreHowToImageJob.perform_now(duplicate.id)
    assert_not_equal @image.reload.screenshot.blob_id, duplicate.reload.screenshot.blob_id
    assert_equal @png, duplicate.image_bytes
    assert_enqueued_with(job: ActiveStorage::PurgeJob, args: [ @image.screenshot.blob ]) do
      @article.save_content!(title: "Example", permissions: [ "Site Admin" ], version: @article.lock_version,
        steps: [ { text: "Removed" } ])
    end
    assert_empty @article.images.reload
    assert_equal @png, duplicate.image_bytes
    assert_enqueued_with(job: ActiveStorage::PurgeJob, args: [ duplicate.screenshot.blob ]) { copy.destroy! }
    assert_no_difference "ActiveStorage::Blob.count" do
      StoreHowToImageJob.perform_now(duplicate.id)
    end
  end
end
