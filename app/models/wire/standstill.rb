# Messages of a project that wait because postie sends nothing at all. No alert could tell of it, since the same jobs
# send the alerts.
class Wire::Standstill < Data.define(:waiting, :since)
  LATE = 1.minute
  TOO_LATE = 10.minutes # also while the jobs seem to run

  class << self
    # Nil while messages go out, or when none has to.
    def of(project)
      deliveries = project.deliveries.waiting
      checks = Cause::Check.running.where(delivery_id: nil, cause: project.causes)
      since = [ due_since(deliveries), checks.minimum(:created_at) ].compact.min

      if since && since < LATE.ago && nothing_goes_out?(since)
        failed = checks.where.not(cause: Cause.outage) # The check of an outage sends one that waits.
        new(waiting: [ deliveries.count + failed.count, 1 ].max, since:)
      end
    end

    private
      # A destination can ask postie to wait, and then nothing is due there.
      def due_since(deliveries)
        turn_now = Destination.where(next_turn_at: [ nil, ..Time.current ])
        deliveries.joins(connection: :destination).merge(turn_now).minimum(:next_attempt_at)
      end

      def nothing_goes_out?(since)
        !Readiness.jobs_run? || (since < TOO_LATE.ago && Delivery.claimed.none? && !sent_lately?)
      end

      def sent_lately?
        last = Attempt.order(id: :desc).pick(:sent_at)
        last.present? && last > TOO_LATE.ago
      end
  end
end
