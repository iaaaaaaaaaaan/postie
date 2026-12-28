module WorkerTestHelper
  private
    # The test database has none, and these go with the transaction of the test.
    def create_queue_tables
      ActiveRecord::Schema.verbose = false
      load Rails.root.join("db/queue_schema.rb")
    end

    def start_worker(kind: "Worker")
      SolidQueue::Process.register(kind:, name: "test", pid: 1)
    end
end
