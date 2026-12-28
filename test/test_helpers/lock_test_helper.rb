module LockTestHelper
  private
    # Starts them behind one lock, so that each comes as far as it can without the others.
    def at_once(count)
      threads = []
      while_nobody_else_writes do
        threads = Array.new(count) { |i| Thread.new { yield i } }
        wait_until_blocked count
      end
      threads.map(&:value)
    end

    # Waits until that many other threads wait for the transaction that writes now.
    def wait_until_blocked(count)
      Timeout.timeout(5) { sleep 0.01 until blocked_threads.size == count }
    end

    def blocked_threads
      Thread.list.select { |thread| thread.backtrace.to_a.any? { |line| line.include?("busy_handler_timeout=") } }
    end

    # SQLite lets one transaction write at a time, and this one is first. The columns of a model come from a query too,
    # for which the other threads would wait in another way.
    def while_nobody_else_writes(&)
      Rails.application.eager_load!
      ApplicationRecord.descendants.each(&:load_schema)

      ApplicationRecord.transaction do
        ApplicationRecord.lease_connection.materialize_transactions
        yield
      end
    end
end
