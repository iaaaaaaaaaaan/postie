# Tells the people of a project of each cause, once when it comes and once when it is over. `alerted_at` is since when
# they know of it.
module Cause::Alerts
  extend ActiveSupport::Concern

  included do
    # Whoever moved a connection knows of what failed there before.
    scope :new_to_people, -> { unsettled.where(alerted_at: nil).where.not(reason: :moved) }
    scope :over_without_a_word, -> { settled.where.not(alerted_at: nil) }

    after_create_commit -> { AlertJob.perform_later }
  end

  class_methods do
    # A fault of postie at one is no reason to keep the others.
    def alert
      new_to_people.or(over_without_a_word).find_each do |cause|
        cause.alert
      rescue => error
        logger.error "postie could not tell of cause #{cause.id}: #{error.class}"
      end
    end
  end

  # When nobody can hear of it now, a later run tells them.
  def alert
    with_lock do
      if settled_at? && alerted_at?
        project.alert(about:, **Cause::News.new(self).when_over)
        update!(alerted_at: nil)
      elsif alerted_at.nil? && needs_somebody?
        update!(alerted_at: Time.current) if project.alert(about:, **Cause::News.new(self).when_new)
      end
    end
  end

  private
    def about
      "cause #{id}"
    end

    # Not while all that failed is on its way again.
    def needs_somebody?
      settled_at.nil? && (deliveries.failed.any? || (outage? && destination.down?))
    end
end
