class WaiverSupportingDocument < ApplicationRecord
  belongs_to :waiver_version
  has_one_attached :file

  validates :uploader_id, :uploader_name, :file, presence: true
end
