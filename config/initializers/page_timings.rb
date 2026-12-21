# One Puma process owns both the sampler and this bounded, in-memory interval.
# Keep only controller/action names and numbers, never paths, parameters, SQL or user identifiers.
class PageTimings
  MAX_REQUESTS = 10_000

  def initialize
    @lock = Mutex.new
  end

  def record(duration, database, page: nil, queries: nil)
    @lock.synchronize do
      return unless @requests && @requests.length < MAX_REQUESTS

      @requests << [ duration, database, page, queries ]
    end
  end

  def stop
    @lock.synchronize { @requests = nil }
  end

  def rotate(id, slot, counters)
    previous, baseline = @lock.synchronize do
      consecutive = @id == id && @slot && slot == @slot + 1 && @requests
      result = [ @requests, @counters ] if consecutive
      @id, @slot, @requests, @counters = id, slot, [], counters
      result
    end
    return {} unless previous

    changes = counters.filter_map do |key, value|
      before = baseline[key]
      [ key, value - before ] if before && (%i[swap_bytes process_swap_bytes].include?(key) || value >= before)
    end.to_h
    { interval: changes.merge(requests: previous.size, capped: previous.size == MAX_REQUESTS,
      response: summary(previous.map(&:first)), database: summary(previous.filter_map { |row| row[1] }),
      pages: slow_pages(previous)).compact }
  end

  private

  # Keep the DB measurements paired with the slowest request for each action.
  def slow_pages(requests)
    requests.group_by { |row| row[2] }.filter_map do |page, rows|
      next unless page

      duration, database, _, queries = rows.max_by(&:first)
      { page: page, count: rows.size, ms: duration.round(1), db_ms: database&.round(1), queries: queries }.compact
    end.max_by(10) { |row| row[:ms] }
  end

  def summary(values)
    return if values.empty?

    values.sort!
    n = values.size
    { median: ((values[(n - 1) / 2] + values[n / 2]) / 2.0).round(1), p95: values[(n * 0.95).ceil - 1].round(1) }
  end
end

PAGE_TIMINGS = PageTimings.new
ActiveSupport::Notifications.monotonic_subscribe("process_action.action_controller") do |_, start, finish, _, payload|
  next unless payload[:format].to_s == "html" && payload[:method] == "GET"
  next if payload[:controller].to_s.start_with?("Admin::Memory") || payload[:controller] == "Rails::HealthController"

  page = "#{payload[:controller].delete_suffix("Controller").underscore}##{payload[:action]}"
  queries = payload[:queries_count] - payload[:cached_queries_count].to_i if payload[:queries_count]
  PAGE_TIMINGS.record((finish - start) * 1000, payload[:db_runtime], page: page, queries: queries)
end
