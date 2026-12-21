class StoreHowToImageJob < ApplicationJob
  retry_on HowToImage::StorageError, wait: :polynomially_longer, attempts: 5
  discard_on ActiveRecord::RecordNotFound

  def perform(image_id)
    HowToImage.find(image_id).store_verified!(retain_original: false)
  end
end
