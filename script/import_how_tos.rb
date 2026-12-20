# Private stdin only. Never echo payloads, exception messages, or raw SQL.
abort "Expected explicit publication request" unless ARGV == [ "publish-pair" ] && !STDIN.tty?
begin
  line = STDIN.gets(8.megabytes)
  raise HowToTransfer::Conflict unless line&.end_with?("\n")
  result = HowToTransfer.import!(line.chomp)
  puts "HOW_TO_VERIFIED " + result.map { |id, count| "#{id}:#{count}" }.join(" ")
rescue StandardError => error
  abort "HOW_TO_STOPPED #{error.class.name}"
end
