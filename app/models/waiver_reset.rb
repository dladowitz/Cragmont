class WaiverReset < ApplicationRecord
  # A new generation changes future annual credit without rewriting any signed record.
  def self.issue!(admin, previous_id)
    transaction do
      WaiverVersion.lock.find_by!(major: 1, minor: 0)
      raise ActiveRecord::StaleObjectError.new(new, "reset") if current_id.to_i != previous_id

      create!(admin_id: admin.id, admin_name: admin.full_name)
    end
  end

  def self.current_id
    maximum(:id)
  end
end
