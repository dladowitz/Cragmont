require "socket"

class ProcessMemory
  GROUPS = {
    web: "Web", worker: "Background workers", scheduler: "Scheduler",
    dispatcher: "Dispatcher", supervisor: "Supervisor", other: "Other"
  }.freeze
  ROLES = {
    "Worker" => :worker, "Scheduler" => :scheduler, "Dispatcher" => :dispatcher,
    "Supervisor(fork)" => :supervisor, "Supervisor" => :supervisor
  }.freeze
  class Unavailable < StandardError; end

  def initialize(proc_root: "/proc", pid: Process.pid, platform: RUBY_PLATFORM, dyno: nil)
    @root = proc_root
    @pid = pid
    @platform = platform
    @dyno = dyno || (DynoMemory.new if Rails.env.production? || Rails.env.staging?)
  end

  def sample
    reading = process_sample
    @dyno && @platform.include?("linux") ? reading.merge(@dyno.sample) : reading
  end

  private

  def process_sample
    if @platform.include?("darwin")
      rss = IO.popen([ "/bin/ps", "-p", @pid.to_s, "-o", "rss=" ], err: File::NULL, &:read)
      return web_only(Integer(rss.strip, 10), :mac_rss)
    end
    raise Unavailable unless @platform.include?("linux")

    pids = process_tree
    readings = pids.filter_map do |pid|
      values = metrics(pid, "smaps_rollup")
      [ pid, values ] if values.key?("Pss")
    end.to_h
    return web_only(metrics(@pid, "status")["VmRSS"], :linux_rss) if readings.empty?

    roles = queue_roles(readings.keys)
    include_swap = readings.values.all? { |values| values.key?("SwapPss") }
    groups = {}
    readings.each do |pid, values|
      group = pid == @pid ? :web : roles.fetch(pid, :other)
      entry = groups[group] ||= { kib: 0, count: 0 }
      entry[:count] += 1
      entry[:kib] += values.fetch("Pss") + (include_swap ? values.fetch("SwapPss") : 0)
    end
    { process_ram_kib: readings.values.sum { |v| v.fetch("Pss") },
      threaded_queue: roles[@pid] == :threaded,
      method: include_swap ? :pss_swap : :pss, groups: groups, skipped: pids.size - readings.size,
      incomplete_tree: !!@incomplete_tree, roles_unavailable: !!@roles_unavailable }
  rescue SystemCallError, ArgumentError
    raise Unavailable
  end

  # Linux records children per thread. Follow only this web process's descendants.
  def process_tree
    seen = Set.new([ @pid ])
    pending = [ @pid ]
    while (pid = pending.pop)
      paths = Dir.glob("#{@root}/#{pid}/task/[0-9]*/children")
      @incomplete_tree = true if paths.empty?
      paths.each do |path|
        File.read(path).split.each do |id|
          child = Integer(id, 10)
          pending << child if seen.add?(child)
        end
      rescue SystemCallError
        @incomplete_tree = true
      end
    end
    seen
  end

  def metrics(pid, file)
    fields = {}
    File.foreach("#{@root}/#{pid}/#{file}") do |line|
      match = /\A(Pss|SwapPss|VmRSS):\s+(\d+) kB\s*\z/.match(line)
      fields[match[1]] = match[2].to_i if match
    end
    fields
  rescue SystemCallError
    {}
  end

  def queue_roles(pids)
    return {} if pids.empty?

    rows = SolidQueue::Process.where(hostname: Socket.gethostname, pid: pids)
      .where(last_heartbeat_at: SolidQueue.process_alive_threshold.ago..)
      .order(:last_heartbeat_at).pluck(:pid, :kind)
    roles = rows.to_h.transform_values { |kind| ROLES.fetch(kind, :other) }
    roles[@pid] = :threaded if rows.include?([ @pid, "Supervisor(async)" ])
    roles
  rescue ActiveRecord::ActiveRecordError, SocketError
    @roles_unavailable = true
    {}
  end

  def web_only(rss, method)
    raise Unavailable unless rss&.positive?

    { method: method, groups: { web: { kib: rss, count: 1 } }, skipped: 0 }
  end
end
