class CccGroupChangeJob < ApplicationJob
  MAX_ATTEMPTS = 3

  def perform(change_id)
    change = CccGroupChange.pending.find_by(id: change_id)
    return unless change

    # Match the admin save's lock order. Keep the user locked until Google
    # responds so a newer local decision cannot be overtaken by this write.
    retry_in = CccGroupChange.transaction do
      user = User.lock.find_by(id: change.user_id)
      change.lock!
      next unless change.status == "pending"
      unless change.current_for?(user)
        change.update!(status: "superseded")
        next
      end

      result = writer.apply(user.email, add: change.add_member)
      change.attempts += 1
      if result == :retry && change.attempts < MAX_ATTEMPTS
        change.save!
        change.attempts.minutes
      else
        change.update!(status: result == :retry ? "failed" : result.to_s)
        nil
      end
    end
    change.schedule(wait: retry_in) if retry_in
  end

  private

  def writer
    CccGroupWriter.new
  end
end
