# Sign the initial state so a user edit only touches checkboxes the admin changed.
class AdminEmailGroupSelection
  def initialize(admin, user)
    @admin = admin
    @user = user
    @email = user.email
    @verifier = Rails.application.message_verifier(:admin_email_groups)
    @changes = {}
  end

  def snapshot(states)
    editable = states.select { |_, status| %i[subscribed unsubscribed].include?(status) }
    return if editable.empty?

    @verifier.generate(editable.transform_values { |status| status == :subscribed ? "1" : "0" },
      purpose: form_purpose, expires_in: 30.minutes)
  end

  def prepare(snapshot, choices, attributes)
    original = @verifier.verified(snapshot.to_s, purpose: form_purpose)
    unless valid_choices?(original, choices)
      @user.errors.add(:base, "Reload the editor and check the group settings before saving.")
      return false
    end

    @changes = original.keys.select { |name| choices[name] != original[name] }.index_with { |name| choices[name] == "1" }
    if @changes.any? && attributes.key?(:email) && User.normalize_value_for(:email, attributes[:email]) != @email
      @user.errors.add(:base, "Save the email change separately, then review Google Groups.")
      return false
    end
    true
  end

  def sync_after_save
    return { notice: "User was updated." } if @changes.empty?

    failed = @user.with_lock do
      policy = UserPolicy.new(User.find_by(id: @admin.id), @user)
      next @changes.keys unless @user.email == @email && !@user.deleted_at? && policy.manage_email_groups? && policy.update?

      # Do not let an older signup job override an explicit group edit.
      @user.update_columns(club_email_group_signup: nil) if @changes.key?("club_email")
      @changes.filter_map do |name, add|
        result = AdminEmailGroup.new(name).apply(@email, add: add)
        name unless %i[added removed already_present already_absent].include?(result)
      end
    end
    return { notice: "User and Google Groups updated." } if failed.empty?

    names = failed.map { |name| AdminEmailGroup::GROUPS.fetch(name).fetch(:label) }
    { alert: "User saved. Couldn’t confirm changes to #{names.to_sentence}. Check the group before trying again." }
  end

  private

  def form_purpose
    "#{@admin.id}:#{@admin.session_version}:#{@user.id}:#{CccGroupChange.fingerprint(@email)}"
  end

  def valid_choices?(original, choices)
    return false unless original.present? && @email.present? && choices.is_a?(ActionController::Parameters)

    choices.keys.sort == original.keys.sort &&
      original.keys.all? { |name| AdminEmailGroup::GROUPS.key?(name) && %w[0 1].include?(choices[name]) }
  end
end
