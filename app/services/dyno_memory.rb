# Read only fixed, numeric controller files in the hosted web container.
class DynoMemory
  def initialize(root: "/sys/fs/cgroup")
    @root = root
  end

  def allowance
    value = bytes(limit_file)
    value if value&.positive?
  end

  def sample
    limit = allowance
    return {} unless limit

    if limit_file == "memory.max"
      resident = bytes("memory.current")
      swap = bytes("memory.swap.current")
      total = resident + swap if resident && swap
    else
      total = bytes("memory/memory.memsw.usage_in_bytes")
    end

    { quota_bytes: limit, dyno_bytes: total&.positive? ? total : nil }.compact
  end

  private

  def limit_file
    File.file?(File.join(@root, "memory.max")) ? "memory.max" : "memory/memory.limit_in_bytes"
  end

  def bytes(path)
    raw = File.read(File.join(@root, path), 32).strip
    return unless raw.match?(/\A\d+\z/)

    value = raw.to_i
    # v1 represents an unlimited cgroup with a page-aligned value near LONG_MAX.
    value if value < 2**60
  rescue SystemCallError
    nil
  end
end
