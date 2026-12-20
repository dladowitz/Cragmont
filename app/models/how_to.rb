class HowTo < ApplicationRecord
  has_many :images, class_name: "HowToImage", dependent: :delete_all

  ROLES = [ "Super admin", "Finance admin", "Trip admin", "Campsite coordinator" ].freeze

  validate :valid_permissions

  def status
    published? ? "Published" : "Draft"
  end

  def save_content!(title:, permissions:, steps:, version:, set_to_draft: false)
    check_version!(version)
    instructions = steps.map do |step|
      id = images.find(step[:image_id]).id if step[:image_id].present? && step[:remove] != "1"
      { "text" => step[:text].to_s.strip, "image_id" => id }
    end
    self.content = { "permissions" => Array(permissions).compact_blank.uniq, "title" => title.to_s.strip, "steps" => instructions }
    invalid_content!("Add a title and instructions for each step.") if content["title"].blank? ||
      steps.empty? || content["steps"].any? { |step| step["text"].blank? }

    uploads = steps.map do |step|
      next unless step[:upload].present?

      HowToImage.encode(step[:upload]) || invalid_content!("Choose PNG or JPEG screenshots up to 8 MB and 20 megapixels each.")
    end
    transaction do
      save! if new_record?
      updated = content.deep_dup
      uploads.each_with_index do |png, index|
        updated["steps"][index]["image_id"] = images.create!(png: png).id if png
      end
      self.published = false if set_to_draft
      update!(content: updated)
      discard_unused_images if saved_change_to_lock_version?
    end
  end

  def duplicate_as_draft!
    with_lock do
      data = content.deep_dup
      data["title"] = "Copy of #{data.fetch('title')}"
      copy = self.class.create!(content: data, published: false)
      data.fetch("steps").each do |step|
        next unless step["image_id"]

        source = images.find(step["image_id"])
        step["image_id"] = copy.images.create!(png: source.png).id
      end
      copy.update!(content: data)
      copy
    end
  end

  def publish!(version:)
    check_version!(version)
    update!(published: true)
  end

  def move_to_draft!(version:)
    check_version!(version)
    update!(published: false)
  end

  private

  def valid_permissions
    roles = content&.fetch("permissions", nil) || []
    unless roles.is_a?(Array) && (roles - ROLES).empty?
      errors.add(:base, "Choose only the listed roles.")
      return
    end
    errors.add(:base, "Save at least one role under Permissions needed before publishing.") if published? && roles.empty?
  end

  def discard_unused_images
    ids = content["steps"].pluck("image_id").compact
    images.where.not(id: ids).delete_all
  end

  def check_version!(version)
    raise ActiveRecord::StaleObjectError.new(self, "update") unless version.to_s == lock_version.to_s
  end

  def invalid_content!(message)
    errors.add(:base, message)
    raise ActiveRecord::RecordInvalid.new(self)
  end
end
