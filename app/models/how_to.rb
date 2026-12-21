class HowTo < ApplicationRecord
  has_many :images, class_name: "HowToImage", dependent: :destroy

  ROLES = [ "Super Admin", "Site Admin", "Finance admin", "Trip admin", "Technical admin", "Campsite coordinator" ].freeze

  AUDIENCES = [ "Member", "Non-member" ].freeze

  scope :admin_guides, -> { where(public_guide: false) }
  scope :public_guides, -> { where(public_guide: true) }
  scope :published_public, -> { public_guides.where(published: true) }

  validate :valid_permissions

  def self.search(query)
    articles = order(updated_at: :desc)
    return articles if query.blank?

    term = "%#{sanitize_sql_like(query.strip)}%"
    articles.where(<<~SQL, term: term)
      jsonb_path_query_array(content, '$.** ? (@.type() == "string")')::text ILIKE :term
    SQL
  end

  # Older transfers and forms open during the rename can still use the previous label.
  def self.canonical_permissions(roles, legacy: false)
    roles.map do |role|
      next role if !legacy && role == "Super Admin"

      /\Asuper[ -]admin\z/i.match?(role.to_s) ? "Site Admin" : role
    end.uniq
  end

  def role_options
    public_guide? ? AUDIENCES : ROLES
  end

  def status
    published? ? "Published" : "Draft"
  end

  def save_content!(title:, permissions:, steps:, version:, set_to_draft: false)
    check_version!(version)
    instructions = steps.map do |step|
      id = images.select(:id).find(step[:image_id]).id if step[:image_id].present? && step[:remove] != "1"
      { "text" => step[:text].to_s.strip, "image_id" => id }
    end
    roles = Array(permissions).compact_blank.uniq
    roles = self.class.canonical_permissions(roles) unless public_guide?
    self.content = { "permissions" => roles, "title" => title.to_s.strip, "steps" => instructions }
    invalid_content!("Add a title and instructions for each step.") if content["title"].blank? ||
      steps.empty? || content["steps"].any? { |step| step["text"].blank? }

    uploads = steps.map.with_index(1) do |step, number|
      next unless step[:upload].present?

      HowToImage.encode(step[:upload]) || invalid_content!("Step #{number} needs a valid PNG or JPEG screenshot.")
    rescue ArticleImage::LimitExceeded => error
      invalid_content!("Step #{number}. #{error.message}")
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

  def image_bytes(image_id)
    # Skip the legacy binary column unless the attachment is unavailable.
    images.select(:id).find(image_id).image_bytes
  end

  def duplicate_as_draft!
    with_lock do
      data = content.deep_dup
      data["title"] = "Copy of #{data.fetch('title')}"
      copy = self.class.create!(content: data, published: false, public_guide: public_guide?)
      data.fetch("steps").each do |step|
        next unless step["image_id"]

        step["image_id"] = copy.images.create!(png: image_bytes(step["image_id"])).id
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
    unless roles.is_a?(Array) && (roles - role_options).empty?
      errors.add(:base, "Choose only the listed roles.")
      return
    end
    return unless published? && roles.empty?

    errors.add(:base, public_guide? ? "Select Member, Non-member, or both before publishing." : "Save at least one role under Permissions needed before publishing.")
  end

  def discard_unused_images
    ids = content["steps"].pluck("image_id").compact
    images.where.not(id: ids).destroy_all
  end

  def check_version!(version)
    raise ActiveRecord::StaleObjectError.new(self, "update") unless version.to_s == lock_version.to_s
  end

  def invalid_content!(message)
    errors.add(:base, message)
    raise ActiveRecord::RecordInvalid.new(self)
  end
end
