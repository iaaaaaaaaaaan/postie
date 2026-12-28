# Whether postie does its work: it stores webhooks, and its jobs send the messages.
module Readiness
  class << self
    def fault
      write_to_disk
      "The background jobs do not run, so postie sends no message." unless jobs_run?
    rescue ActiveRecord::ActiveRecordError => error
      "postie cannot store webhooks. #{error.message}"
    end

    private
      # A full disk can still be read. SQLite leaves this number to the app, and postie has no other use for it.
      def write_to_disk
        ApplicationRecord.connection.execute("PRAGMA user_version = 1")
      end

      def jobs_run?
        SolidQueue::Process.exists?(kind: "Worker", last_heartbeat_at: SolidQueue.process_alive_threshold.ago..)
      end
  end
end
