class WaiverVersion < ApplicationRecord
  V2_START_YEAR = 2027
  LAWYER_FIELDS = %w[name firm email phone website_url].freeze
  PUBLICATION_FIELDS = {
    description: "a reason for the update",
    acknowledgement: "the plain-language acknowledgment",
    release: "the full legal release"
  }.freeze

  scope :published, -> { where.not(published_at: nil) }
  scope :drafts, -> { where(published_at: nil) }
  scope :newest, -> { order(major: :desc, minor: :desc) }

  has_many :supporting_documents, -> { order(:id) }, class_name: "WaiverSupportingDocument", dependent: :restrict_with_exception

  validates :major, numericality: { only_integer: true, greater_than: 0 }
  validates :minor, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :legal_cost, numericality: { greater_than_or_equal_to: 0, less_than: 10_000_000_000 }, allow_nil: true
  validates *PUBLICATION_FIELDS.keys, :publisher_name, presence: true, if: :published?
  validates :description, presence: true, on: :update
  validate :printable_sections, unless: :original?
  validate :available_people
  validate :valid_lawyer_contacts
  attr_readonly :major, :minor

  def self.bootstrap!
    find_or_create_by!(major: 1, minor: 0) do |version|
      version.assign_attributes(description: "Original Cragmont waiver",
        acknowledgement: TripSignupWaiver.acknowledgement_text, release: TripSignupWaiver.text,
        published_at: Time.current, publisher_name: "Imported from Cragmont")
    end
    find_or_create_by!(major: 2, minor: 0)
  end

  def self.for_year(year)
    # Only the 2027 transition depends on the trip date. Later releases take effect on publication.
    releases = published.newest
    releases = releases.where(major: 1) if year < V2_START_YEAR
    releases.first!
  end

  def self.start_draft!(base, major_release:)
    transaction do
      # Serialize numbering and publication on the immutable imported record.
      lock.find_by!(major: 1, minor: 0)
      raise ActiveRecord::StaleObjectError.new(base, "draft") unless published.newest.first! == base

      if major_release
        raise ActiveRecord::StaleObjectError.new(base, "draft") if drafts.where(minor: 0).exists?
        create!(major: base.major + 1, minor: 0)
      else
        raise ActiveRecord::StaleObjectError.new(base, "draft") if drafts.exists?(major: base.major)
        create!(major: base.major, minor: base.minor + 1,
          acknowledgement: base.acknowledgement, release: base.release)
      end
    end
  end

  def number
    format("v%d.%03d", major, minor)
  end

  def published?
    published_at.present?
  end

  def major_release?
    minor.zero?
  end

  def original?
    major == 1 && major_release?
  end

  def readonly?
    super || published_at_in_database.present?
  end

  def applies_to
    return "trips starting in #{V2_START_YEAR} and onward" if major > 1

    self.class.published.where("major > 1").exists? ? "trips before #{V2_START_YEAR}" : "all trips"
  end

  def missing_publication_items
    PUBLICATION_FIELDS.filter_map { |field, label| label if self[field].blank? }
  end

  def update_draft(attributes, uploader:)
    uploads = Array(attributes[:document_uploads]).compact_blank
    removals = Array(attributes[:remove_document_ids]).compact_blank
    assign_attributes(attributes.except(:document_uploads, :remove_document_ids))
    return save if uploads.empty? && removals.empty?
    return false unless uploads.empty? || valid_document_uploads?(uploads)

    # A file-only draft change must also advance the optimistic lock before publishing.
    updated_at_will_change!
    transaction do
      next false unless save

      supporting_documents.where(id: removals).destroy_all if removals.any?
      attach_documents(uploads, uploader)
      true
    end
  end

  # The published record stays read-only. Only new supporting records are inserted.
  def append_documents(uploads, uploader:)
    return false unless published? && valid_document_uploads?(uploads)

    transaction { attach_documents(uploads, uploader) }
    true
  end

  def author_ids=(values)
    self.author_snapshots = selected_people(:author_snapshots, values)
  end

  def reviewer_ids=(values)
    self.reviewer_snapshots = selected_people(:reviewer_snapshots, values)
  end

  def lawyer_contacts=(entries)
    self[:lawyer_contacts] = Array(entries).filter_map do |entry|
      next unless entry.respond_to?(:to_h)

      entry.to_h.stringify_keys.slice(*LAWYER_FIELDS)
        .transform_values { |value| value.to_s.strip }.compact_blank.presence
    end
  end

  def publish!(admin, expected_lock:)
    with_lock do
      raise ActiveRecord::StaleObjectError.new(self, "publish") if published? || lock_version != expected_lock

      self.class.lock.find_by!(major: 1, minor: 0)
      update!(published_at: Time.current, publisher_name: admin.full_name, publisher_id: admin.id)
    end
  end

  private

  def valid_document_uploads?(uploads)
    if uploads.empty?
      errors.add(:base, "Choose at least one file to upload.")
    elsif !uploads.all? { |file| WaiverDocumentUpload.valid?(file) }
      errors.add(:supporting_documents, "must be PDF or Word files of 10 MB or less each. Select the files again.")
    else
      return true
    end
    false
  end

  def attach_documents(uploads, uploader)
    uploads.each do |file|
      supporting_documents.create!(file: file, uploader_id: uploader.id, uploader_name: uploader.full_name)
    end
  end

  def valid_lawyer_contacts
    lawyer_contacts.each_with_index do |contact, index|
      if contact["email"].present? && !URI::MailTo::EMAIL_REGEXP.match?(contact["email"])
        errors.add(:base, "Enter a valid email address for lawyer #{index + 1}.")
      end
      if contact["website_url"].present? && !ApplicationController.helpers.safe_external_url(contact["website_url"])
        errors.add(:base, "Enter a website starting with https:// or http:// for lawyer #{index + 1}.")
      end
    end
  end

  # Keep the names shown to the publisher even if an account is later renamed or deleted.
  def selected_people(attribute, values)
    ids = values.compact_blank.map(&:to_s).uniq
    previous = attribute_in_database(attribute).index_by { |person| person.fetch("id").to_s }
    users = User.select(:id, :first_name, :last_name).where(id: ids).index_by { |user| user.id.to_s }
    people = ids.filter_map do |id|
      user = users[id]
      user ? { "id" => user.id, "name" => user.full_name } : previous[id]
    end
    @unavailable_people ||= {}
    @unavailable_people[attribute] = people.size != ids.size
    people
  end

  def available_people
    errors.add(:base, "A selected person is unavailable. Check the people listed and save again.") if @unavailable_people&.value?(true)
  end

  def printable_sections
    %i[acknowledgement release].each do |field|
      next if self[field].blank?

      text = WaiverMarkdown.new(self[field]).text
      errors.add(field, "must contain visible text") if text.blank?
      # Prawn's built-in Helvetica requires WinAnsi. Never replace legal wording silently.
      begin
        text.encode("Windows-1252")
      rescue Encoding::UndefinedConversionError => error
        errors.add(field, "contains a character the PDF cannot print (#{error.error_char})")
      end
    end
  end
end
