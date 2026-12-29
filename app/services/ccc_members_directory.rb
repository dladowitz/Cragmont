class CccMembersDirectory < CccDirectoryClient
  SCOPE = "https://www.googleapis.com/auth/admin.directory.group.member.readonly"

  def initialize(key: ENV["CCC_DIRECTORY_SERVICE_ACCOUNT_JSON"], subject: ENV["CCC_DIRECTORY_SUBJECT"])
    @key = key
    @subject = subject
  end

  def lookup(email)
    lookup_at(email, MEMBERS_PATH)
  end

  def memberships(email)
    groups = { "Members" => GROUP }
    AdminEmailGroup::GROUPS.each_value { |group| groups[group[:label]] = group[:address] }
    groups.transform_values { |address| lookup_at(email, "/admin/directory/v1/groups/#{address}/members") }
  end

  private

  def lookup_at(email, members_path)
    return :not_found unless email.present? && email.bytesize <= 254 && URI::MailTo::EMAIL_REGEXP.match?(email)
    return :unavailable if @key.blank? || @subject.blank?

    @token ||= access_token
    return :unavailable if @token.blank?

    path = "#{members_path}/#{ERB::Util.url_encode(email)}"
    response = directory_http.get(path, { fields: "email,type,status" }, { "Authorization" => "Bearer #{@token}" })
    return :absent if missing_member?(response, email) || unrecognized_member_key?(response)
    return :not_found if response.status == 404
    return :unavailable unless response.status == 200

    entry = JSON.parse(response.body)
    return :unavailable unless entry.is_a?(Hash) && entry["email"].is_a?(String)
    return :not_found unless entry["type"] == "USER" && entry["email"].casecmp?(email)
    return :unavailable if entry["status"].blank?

    entry["status"] == "ACTIVE" ? :matched : :not_found
  rescue StandardError
    # Provider errors may contain credentials, request URLs or directory responses.
    :unavailable
  end
end
