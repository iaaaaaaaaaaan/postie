module LockTestHelper
  private
    # Waits until that many other connections to the test database wait for a lock.
    def wait_until_blocked(count)
      Timeout.timeout(5) do
        sleep 0.01 until ActiveRecord::Base.uncached { blocked_connections } == count
      end
    end

    def blocked_connections
      ActiveRecord::Base.lease_connection.select_value(<<~SQL)
        SELECT count(DISTINCT pid) FROM pg_locks WHERE NOT granted AND pid IN (
          SELECT pid FROM pg_locks JOIN pg_database ON pg_database.oid = database WHERE datname = current_database()
        )
      SQL
    end
end
