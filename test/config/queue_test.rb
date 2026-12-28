require "test_helper"

class QueueTest < ActiveSupport::TestCase
  test "two slow destinations and a slow mail server leave a thread to the messages of others" do
    workers = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/queue.yml")).dig("production", "workers")

    assert_operator workers.sole["threads"], :>, 2 * Destination::Line::PLACES + AlertJob.concurrency_limit
  end

  test "the database has a connection for each thread of the jobs, and two more" do
    workers = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/queue.yml")).dig("production", "workers")
    most = with_threads("1") { ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/database.yml")) }

    assert_operator most.dig("production", "primary", "max_connections"), :>=, workers.sole["threads"] + 2
  end

  test "a stop waits as long for a message on its way as postie waits for the answer to it" do
    longest_try = Destination::OverHttp::TIMEOUTS.values_at(:open_timeout, :read_timeout).sum

    assert_operator SolidQueue.shutdown_timeout, :>=, longest_try
  end

  private
    # As RAILS_MAX_THREADS sets it for the web server.
    def with_threads(number)
      before, ENV["RAILS_MAX_THREADS"] = ENV["RAILS_MAX_THREADS"], number
      yield
    ensure
      ENV["RAILS_MAX_THREADS"] = before
    end
end
