class DatabaseStorageCheckJob < ApplicationJob
  def perform
    storage = DatabaseStorage.measure
    return unless storage.over_threshold?

    failure = nil
    User.joins(:roles).where(roles: { slug: "super_admin" }).where.not(email: [ nil, "" ]).find_each do |user|
      DatabaseStorageAlert.find_or_create_by!(user: user).deliver_once(storage)
    rescue StandardError => error
      # Continue with other recipients. The next check can retry failed deliveries.
      failure ||= error
    end
    raise failure if failure
  end
end
