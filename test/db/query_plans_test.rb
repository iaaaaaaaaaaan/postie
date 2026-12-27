require "test_helper"

# While SQLite reads, no other request of the web server goes on, and while a transaction writes, every webhook waits.
# So none of these goes through all events, or through all deliveries for each of a few. SQLite plans by the indexes
# alone, so a small table shows what a large one gets.
class QueryPlansTest < ActiveSupport::TestCase
  QUERIES = {
    "the events of a quiet hour" => -> { Wire.new(range: "hour").events.newest_first },
    "the events of a source in a quiet hour" => -> {
      Wire.new(source: Source.first, range: "hour").events.newest_first
    },
    "the events that need attention" => -> { Wire.new(attention: "1").events.newest_first },
    "the events of a cause" => -> { Wire.new(cause: Cause.new(id: 1)).events.newest_first },
    "the failed deliveries that are there as copies" => -> { Delivery.failed.as_copies(Delivery.failed) },
    "the events that are too old" => -> { Event.where(created_at: ...Event::KEPT_FOR.ago).limit(100).select(:id) }
  }

  QUERIES.each do |what, query|
    test "SQLite finds #{what} by an index" do
      plan = steps_of(instance_exec(&query))

      assert_empty plan.grep(/SCAN (events|mine|copies|others)/), plan.join("\n")
      assert_empty plan.grep(/(events|copies|others) USING .*\((connection_id|source_id)=\?\)/), plan.join("\n")
    end
  end

  private
    def steps_of(query)
      query.explain.inspect.lines.grep(/^\d+\|/)
    end
end
