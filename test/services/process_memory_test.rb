require "test_helper"
require "tmpdir"

class ProcessMemoryTest < ActiveSupport::TestCase
  setup do
    @root = Dir.mktmpdir
    @reader = ProcessMemory.new(proc_root: @root, pid: 100, platform: "linux")
  end

  teardown { FileUtils.remove_entry(@root) }

  test "sums proportional shares once per process including children forked by other threads" do
    process(100, 400, children: [ 101, 106 ])
    process(101, 50, role: "Supervisor(fork)", children: [ 102, 103, 104, 105 ])
    process(102, 200, role: "Worker")
    process(103, 100, role: "Worker")
    process(104, 80, role: "Dispatcher")
    process(105, 70, role: "Scheduler")
    process(106, 20)
    process(107, 9000)
    FileUtils.mkdir_p("#{@root}/100/task/110")
    File.write("#{@root}/100/task/110/children", "101 106")

    sample = @reader.sample
    assert_equal :pss_swap, sample[:method]
    assert_equal 0, sample[:skipped]
    assert_equal({ web: 410, supervisor: 60, worker: 320, dispatcher: 90, scheduler: 80, other: 30 },
      sample[:groups].transform_values { |entry| entry[:kib] })
    assert_equal 2, sample[:groups][:worker][:count]
    assert_equal 7, sample[:groups].values.sum { |entry| entry[:count] }
  end

  test "missing SwapPss leaves swap out across all groups and disappearing processes are reported" do
    process(100, 100, children: [ 101, 102 ])
    process(101, 200, role: "Worker")
    File.write("#{@root}/101/smaps_rollup", "Pss: 200 kB\nSwap: 2000 kB\n")
    sample = @reader.sample
    assert_equal :pss, sample[:method]
    assert_equal 300, sample[:groups].values.sum { |entry| entry[:kib] }
    assert_equal 1, sample[:skipped]
    assert sample[:incomplete_tree]
  end

  test "RSS fallback reports only the web process and never sums shared RSS" do
    process(100, nil, children: [ 101 ])
    process(101, nil)
    assert_raises(ProcessMemory::Unavailable) { @reader.sample }
    File.write("#{@root}/100/status", "VmRSS: 12345 kB\n")
    File.write("#{@root}/101/status", "VmRSS: 67890 kB\n")
    assert_equal({ method: :linux_rss, groups: { web: { kib: 12345, count: 1 } }, skipped: 0 }, @reader.sample)
  end

  private

  def process(pid, pss, role: nil, children: [])
    path = "#{@root}/#{pid}"
    FileUtils.mkdir_p("#{path}/task/#{pid}")
    File.write("#{path}/task/#{pid}/children", children.join(" "))
    File.write("#{path}/smaps_rollup", "Rss: 99999 kB\nPss: #{pss} kB\nSwapPss: 10 kB\n") if pss
    return unless role

    SolidQueue::Process.create!(pid: pid, name: "private-#{pid}", kind: role,
      hostname: Socket.gethostname, last_heartbeat_at: Time.current)
  end
end
