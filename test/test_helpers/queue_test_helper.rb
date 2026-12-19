# For tests with a frozen clock.
module QueueTestHelper
  extend ActiveSupport::Concern

  included do
    setup do
      test = self
      @waits = []
      waits = @waits
      Destination.define_method(:sleep) { |seconds| test.travel (waits << seconds).last, with_usec: true }
    end
    teardown { Destination.remove_method(:sleep) }
  end

  private
    # The jobs that are due now, and the due ones that they leave.
    def run_due_jobs
      nil until perform_enqueued_jobs(at: Time.current).zero?
    end

    # As time goes by, each job at its time, which the adapter for tests keeps as a float.
    def run_jobs_for(duration)
      over = Time.current + duration

      while (time = enqueued_jobs.map { Time.zone.at(it[:at] || 0).round(6) }.min) && time <= over
        travel_to time, with_usec: true if time.future?
        run_due_jobs
      end
      travel_to over if over.future?
    end
end
