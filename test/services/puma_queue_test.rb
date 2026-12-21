require "test_helper"
require "open3"

class PumaQueueTest < ActiveSupport::TestCase
  test "hosted primary and queue pools match the staging rollout" do
    databases = Rails.application.config.database_configuration
    %w[primary queue].each do |role|
      staging = databases.fetch("staging").fetch(role).fetch("max_connections")
      production = databases.fetch("production").fetch(role).fetch("max_connections")
      assert staging == production && production.positive?
    end
  end

  test "staging and production use threaded jobs without changing development" do
    %w[staging production development].each do |environment|
      # Load Puma's DSL alone, without booting Rails or starting a queue.
      output, status = Open3.capture2({ "RAILS_ENV" => environment, "SOLID_QUEUE_IN_PUMA" => "1" },
        RbConfig.ruby, "-rpuma", "-rpuma/configuration", "-e", <<~CODE)
          config = Puma::Configuration.new(config_files: ["config/puma.rb"])
          config.load
          config.clamp
          print config.options[:solid_queue_mode] || :fork
        CODE
      assert status.success?
      assert_equal environment == "development" ? "fork" : "async", output
    end
  end
end
