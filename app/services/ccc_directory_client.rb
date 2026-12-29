require "googleauth"

class CccDirectoryClient
  GROUP = "members@cragmontclimbingclub.org"
  MEMBERS_PATH = "/admin/directory/v1/groups/#{GROUP}/members"

  private

  def missing_member?(response, email)
    return false unless response.status == 404

    error = JSON.parse(response.body).dig("error", "errors", 0)
    error && error["reason"] == "notFound" &&
      [ "memberKey", email ].any? { |key| error["message"].to_s.end_with?(": #{key}") }
  end

  # Directory can return this exact error for an unknown email even when
  # supplied in the URL. This is never proof that a deletion succeeded.
  def unrecognized_member_key?(response)
    return false unless response.status == 400

    errors = JSON.parse(response.body).dig("error", "errors")
    errors.is_a?(Array) && errors.size == 1 && errors.first["reason"] == "required" &&
      errors.first["message"] == "Missing required field: memberKey"
  end

  def directory_http
    @directory_http ||= Faraday.new(url: "https://admin.googleapis.com", request: { open_timeout: 3, timeout: 5 })
  end

  def access_token
    key = JSON.parse(@key)
    return unless key["type"] == "service_account" && key["project_id"].present?
    return unless key.fetch("universe_domain", "googleapis.com") == "googleapis.com"

    credentials = Google::Auth::ServiceAccountCredentials.make_creds(
      token_credential_uri: "https://oauth2.googleapis.com/token",
      json_key_io: StringIO.new(@key), scope: self.class::SCOPE, default_connection: directory_http
    )
    credentials.sub = @subject
    credentials.fetch_access_token!["access_token"]
  end
end
