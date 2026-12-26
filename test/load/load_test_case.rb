require "test_helper"
require "test_helpers/fake_endpoint"
require "test_helpers/production_postie"

# What postie promises under load, when it is killed, when a destination is slow, and when its database goes away. Each file
# in this folder starts a postie in production mode, with its job processes and with databases of its own, sends webhooks to
# it, and looks at what arrives at an endpoint of the test. It prints the times, and fails when postie misses a promise.
#
#   bin/rails test test/load/burst.rb
#
# These tests take minutes, and their times depend on the computer and on what else it does. So their names do not end in
# _test.rb, and neither bin/rails test nor CI runs them. Name the file, since bin/rails test test/load finds none. To see what
# a change does to them, run one without and with it, in turns and more than once.
class LoadTestCase < ActiveSupport::TestCase
  # What postie took but did not finish, as when it was killed, goes out 5 to 10 minutes later, see Delivery.recover.
  RECOVERED = 11.minutes

  Sent = Data.define(:number, :at, :answered_at, :status) do
    def wait = answered_at - at
  end

  # An endpoint that keeps when each message came. A block with a sleep makes it slow.
  class Endpoint < FakeEndpoint
    Message = Data.define(:number, :delivery, :at)

    attr_reader :messages

    def initialize(&before_answer)
      @messages = []
      super(max_threads: 32) do |request|
        message = Message.new(LoadTestCase.number_in(request.body), request.headers["webhook-id"], LoadTestCase.now)
        @messages << message
        before_answer&.call message
        [ 200, {}, [ "ok" ] ]
      end
    end

    def missing(webhooks) = webhooks.map(&:number) - messages.map(&:number)

    # The webhooks whose message came more than once, each with the IDs that it came under.
    def repeated = messages.group_by(&:number).transform_values { it.map(&:delivery) }.select { |_, deliveries| deliveries.many? }

    # How long after its webhook each message came, the first time.
    def waits(webhooks)
      came = messages.reverse.index_by(&:number)
      webhooks.map { came.fetch(it.number).at - it.at }
    end
  end

  setup { @endpoints = [] }

  teardown do
    FileUtils.cp @postie.log, Rails.root.join("log/#{name}.log") if @postie && !passed?
    @postie&.stop
    @endpoints.each(&:stop)
  end

  def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  def self.number_in(body) = body[/\A{"number":(\d+)/, 1].to_i
  delegate :now, to: :class

  private
    def start_postie(...) = @postie = ProductionPostie.new(...)
    def start_endpoint(&) = Endpoint.new(&).tap { @endpoints << it }

    # Webhooks with as many commits of a repository as that size takes.
    def pushes(count, first: 1, bytes: 19.kilobytes)
      Array.new(count) do |index|
        commits = Array.new(bytes / 200) do # 199 bytes each
          { id: SecureRandom.hex(20), message: "Fix the total of an invoice with 2 taxes", timestamp: "2026-12-01T09:30:00Z", author: { name: "Ada", email: "ada@example.com" }, new: true }
        end
        { number: first + index, commits: }.to_json
      end
    end

    # Sends each at its time, whether postie is done with the others or not, as many senders do. Gives them once all have an
    # answer.
    def send_webhooks(url, bodies, per_second:, **headers)
      start = now

      bodies.each_with_index.map { |body, index|
        Thread.new do
          sleep [ start + index.fdiv(per_second) - now, 0 ].max
          sent_at = now
          status = status_of(url, body, headers)
          Sent.new(self.class.number_in(body), sent_at, now, status)
        end
      }.map(&:value)
    end

    # Nil when no answer came.
    def status_of(url, body, headers)
      uri = URI(url)
      Net::HTTP.start(uri.host, uri.port, read_timeout: 120) { it.post(uri.path, body, "content-type" => "application/json", **headers).code.to_i }
    rescue SystemCallError, IOError, Timeout::Error
      nil
    end

    def assert_all_arrive(webhooks, endpoint, within: 3.minutes)
      wait(within) { endpoint.missing(webhooks).empty? }
      assert_empty endpoint.missing(webhooks), "Did not arrive"
    end

    # What was on its way when postie lost its process or its database comes once more, under the same ID, and nothing else.
    def assert_only_repeats(on_their_way, endpoint)
      assert_empty endpoint.repeated.keys - on_their_way.map(&:number), "Came again, though the first request was over"
      endpoint.repeated.each { |number, deliveries| assert_equal deliveries.first(1) * 2, deliveries, "The IDs of message #{number}" }
    end

    def assert_comes(what, within:, &)
      assert wait(within, &), "#{what} did not come"
    end

    # Whether the block is true before the time is over.
    def wait(seconds)
      limit = now + seconds
      sleep 0.1 until (done = yield) || now > limit
      done
    end

    def report(what, waits)
      sorted = waits.sort
      times = { p50: 0.5, p99: 0.99, last: 1 }.map { |name, share| "#{name} #{format("%5.2f", sorted[(sorted.size * share).ceil - 1])} s" }
      say what, *times, "of #{sorted.size}"
    end

    def say(what, *numbers)
      puts [ "  #{what.ljust(40)}", *numbers, "load #{`uptime`[/averages?: (\S+?),? /, 1]}" ].join("  ")
    end
end
