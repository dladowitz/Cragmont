# The web server owns this timer so the measurement sees the same process
# tree as a live request. Never sleep with a database connection checked out.
module MemoryRecorder
  @mutex = Mutex.new

  def self.start
    @mutex.synchronize do
      return if @thread&.alive?

      @thread = Thread.new do
        Thread.current.name = "memory-recorder"
        loop do
          deadline = Rails.application.executor.wrap { MemoryRecording.capture }
          break unless deadline

          sleep [ deadline - Time.current, 0.1 ].max
        rescue ActiveRecord::ConnectionNotEstablished, ActiveRecord::ConnectionTimeoutError, ActiveRecord::StatementInvalid
          sleep 30
        end
      end
    end
  end
end
