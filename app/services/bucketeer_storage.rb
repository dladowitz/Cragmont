class BucketeerStorage
  LIMIT = 5_000_000_000

  def self.hosted?(environment = Rails.env)
    %w[staging production].include?(environment)
  end

  def self.measure
    return unless hosted?

    # Use only the named Active Storage connection, never ambient AWS credentials.
    ActiveStorage::Blob.services # Load the registry and its service configurations.
    config = Rails.application.config.active_storage.service_configurations.fetch("bucketeer").symbolize_keys
    options = config.slice(:region, :access_key_id, :secret_access_key)
    return unless config[:bucket].present? && options.size == 3 && options.values.all?(&:present?)

    client = Aws::S3::Client.new(**options, logger: nil, http_wire_trace: false,
      retry_limit: 0, http_open_timeout: 2, http_read_timeout: 3)
    new(client, config[:bucket]).measure
  rescue StandardError
    # SDK exceptions may contain identifiers or request details.
    nil
  end

  def initialize(client, bucket)
    @client, @bucket = client, bucket
  end

  def measure
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
    request = { bucket: @bucket }
    used = 0
    loop do
      return if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

      page = @client.list_objects_v2(request.dup)
      used += page.contents.sum(&:size)
      break if page.is_truncated == false

      token = page.next_continuation_token
      return if token.blank? || token == request[:continuation_token]

      request[:continuation_token] = token
    end
    { used: used, remaining: LIMIT - used, percent: 100.0 * used / LIMIT, measured_at: Time.current.iso8601 }
  rescue StandardError
    # Never expose partial totals, object keys or raw service errors.
    nil
  end
end
