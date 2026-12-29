class ProfileEmailGroupPreference
  def initialize(user)
    @user = user
    @email = user.email
    @version = user.session_version
    @verifier = Rails.application.message_verifier(:profile_email_group)
  end

  def snapshot(checked)
    @verifier.generate(checked ? "1" : "0", purpose: purpose, expires_in: 30.minutes)
  end

  def prepare(token, choice, attributes)
    return true if token.nil? && choice.nil?

    original = @verifier.verified(token.to_s, purpose: purpose)
    unless original && @email.present? && %w[0 1].include?(choice)
      @user.errors.add(:base, "Reload Edit profile and check your Everyone Email Group setting before saving.")
      return false
    end
    return true if original == choice

    if attributes.key?(:email) && User.normalize_value_for(:email, attributes[:email]) != @email
      @user.errors.add(:base, "Save your email change first, then update your Everyone Email Group subscription.")
      return false
    end

    @subscribe = choice == "1"
    true
  end

  def sync_after_save
    return { notice: "Your profile was updated." } if @subscribe.nil?

    result = @user.with_lock do
      next :stale if @user.deleted_at? || @user.email != @email || @user.session_version != @version

      # Supersede pending signup jobs before changing the saved address's subscription.
      @user.update_columns(club_email_group_signup: nil)
      ClubEmailGroup.new.apply(@email, add: @subscribe)
    end
    case result
    when :added, :already_present
      { notice: "You’re subscribed to the Everyone Email Group." }
    when :removed, :already_absent
      { notice: "You’re unsubscribed from the Everyone Email Group." }
    else
      { alert: "Profile saved. We couldn’t confirm the group change. Check your subscription or contact Help." }
    end
  end

  private

  def purpose
    "#{@user.id}:#{@version}:#{CccGroupChange.fingerprint(@email)}"
  end
end
