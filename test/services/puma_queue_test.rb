require "test_helper"
require "open3"

class PumaQueueTest < ActiveSupport::TestCase
  test "only staging opts into the threaded Puma plugin" do
    %w[staging production].each do |environment|
      # Load Puma's DSL alone, without booting Rails or starting a queue.
      output, status = Open3.capture2({ "RAILS_ENV" => environment, "SOLID_QUEUE_IN_PUMA" => "1" },
        RbConfig.ruby, "-rpuma", "-rpuma/configuration", "-e", <<~CODE)
          config = Puma::Configuration.new(config_files: ["config/puma.rb"])
          config.load
          config.clamp
          print config.options[:solid_queue_mode] || :fork
        CODE
      assert status.success?
      assert_equal environment == "staging" ? "async" : "fork", output
    end
  end
end
