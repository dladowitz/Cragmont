class PurgeUnusedResourceImageJob < ApplicationJob
  def perform(blob_id)
    blob = ActiveStorage::Blob.unattached.find_by(id: blob_id)
    blob.purge if blob&.key&.start_with?(ResourceImages::PREFIX)
  end
end
