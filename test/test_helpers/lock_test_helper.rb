module LockTestHelper
  private
    # Waits until that many other threads wait for the transaction that writes now.
    def wait_until_blocked(count)
      Timeout.timeout(5) { sleep 0.01 until blocked_threads.size == count }
    end

    def blocked_threads
      Thread.list.select { |thread| thread.backtrace.to_a.any? { |line| line.include?("busy_handler_timeout=") } }
    end

    # SQLite lets one transaction write at a time, and this one is first.
    def while_nobody_else_writes(&)
      ApplicationRecord.transaction do
        ApplicationRecord.lease_connection.materialize_transactions
        yield
      end
    end
end
