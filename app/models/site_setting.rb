class SiteSetting < ApplicationRecord
  # Keep the private invite and its QR image together when replacing the attachment.
  has_one_attached :whatsapp_qr

  WHATSAPP_SUBGROUPS = {
    "gym_climbing" => "Gym climbing",
    "outdoor_trips" => "Outdoor trips",
    "aid_climbing" => "Aid climbing",
    "bouldering" => "Bouldering"
  }.freeze
  WHATSAPP_INVITE = %r{\Ahttps://chat\.whatsapp\.com/[a-zA-Z0-9_-]+(?:\?mode=[a-zA-Z0-9_-]+)?\z}

  def whatsapp_invite_url
    url = whatsapp_qr.blob&.custom_metadata&.dig("invite_url")
    url if WHATSAPP_INVITE.match?(url)
  end

  def whatsapp_subgroup_links
    whatsapp_subgroup_invites.slice(*WHATSAPP_SUBGROUPS.keys).select do |_, url|
      url.is_a?(String) && WHATSAPP_INVITE.match?(url)
    end
  end

  DEFAULT_LIABILITY_WARNING = "Cragmont is not a teaching organization. It's a social base camp. We create shared spaces to connect with other climbers. We hope you'll exchange knowledge and learn from one another. However, Cragmont does not test or vet members. It's up to you to decide what knowledge is correct and what might lead to danger. If you are new to climbing, the best way to help with these decisions is to take classes from professional guides."
  DEFAULT_DAY_TRIP_SAFETY_REMINDER = "Climbing is dangerous. Everyone is responsible for checking their own knots, belay setup, anchors, gear, and decisions at the crag."

  validates :liability_warning, :day_trip_safety_reminder, presence: true

  def charge_processing_fee_for?(participant)
    participant.member? ? charge_member_processing_fee? : charge_non_member_processing_fee?
  end

  def self.current
    first_or_create!
  end
end
