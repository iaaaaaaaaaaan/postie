module QueueTestHelper
  private
    # Each job at its time, in a test whose clock goes on.
    def run_jobs_as_time_goes_by
      while enqueued_jobs.any?
        perform_enqueued_jobs(at: Time.current)
        sleep 0.05
      end
    end

    # The jobs that are due now, and the due ones that they leave.
    def run_due_jobs
      nil until perform_enqueued_jobs(at: Time.current).zero?
    end

    # Each job at its time, which the adapter for tests keeps as a float, in a test with a frozen clock.
    def run_jobs_for(duration)
      over = Time.current + duration

      while (time = enqueued_jobs.map { Time.zone.at(it[:at] || 0).ceil(6) }.min) && time <= over
        travel_to time, with_usec: true if time.future?
        run_due_jobs
      end
      travel_to over if over.future?
    end
end
