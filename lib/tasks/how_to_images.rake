namespace :how_to_images do
  desc "Copy and verify how-to screenshots without removing original PNGs"
  task backfill: :environment do
    verified = 0
    failed = 0
    Rails.logger.silence do
      HowToImage.find_each(batch_size: 10) do |image|
        image.store_verified!
        verified += 1
      rescue HowToImage::StorageError, ActiveRecord::RecordNotFound
        failed += 1
      end
    end
    puts "Verified #{verified} screenshots, #{failed} failed."
    abort "Retry the backfill to verify the remaining screenshots." if failed.positive?
  end

  desc "Restore database copies before reverting to a release that only reads PNG columns"
  task restore: :environment do
    restored = 0
    Rails.logger.silence do
      HowToImage.where(png: nil).find_each do |image|
        image.with_lock do
          next if image.png

          image.update!(png: image.image_bytes)
          restored += 1
        end
      end
    end
    puts "Restored #{restored} screenshots."
    abort "Some images still need database copies." if HowToImage.where(png: nil).exists?
  end
end
