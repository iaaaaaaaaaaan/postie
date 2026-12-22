# Fails a test in which a request or a job changes the setup and the change log does not say so, as it would not after an
# update_all. Every test with a request or a job asks this, so nobody has to think of it for a new way to change something.
module SetupWatch
  module Requests
    def process(...) = SetupWatch.over { super }
  end

  module Jobs
    def perform_now = SetupWatch.over { super }
  end

  class << self
    def over
      before = rows
      yield.tap { compare before, rows }
    end

    def models
      ApplicationRecord.descendants.select { it.include?(Recorded) && it.base_class? }
    end

    private
      def compare(before, after)
        changed, told = ((before - after) | (after - before)).partition { |table, *| table != "changes" }
        unsaid = changed.map(&:second) - told.flat_map { |_, places, *| places.split }

        return if unsaid.empty?

        raise Minitest::Assertion, "The setup changed, and the change log does not say so: #{unsaid.uniq.to_sentence}. " \
          "Change it through a save, or skip the column in records_changes when it is no setup."
      end

      # Each row of the setup with its place in the log and a digest, and the log itself, all at one moment. No test counts
      # or logs a query of the schema.
      def rows
        Rails.application.eager_load!
        ApplicationRecord.with_connection { it.select_rows((models.map { rows_of(it) } << log).join(" UNION ALL "), "SCHEMA") }
      end

      def rows_of(model)
        subject = model.part_of ? model.reflect_on_association(model.part_of) : model
        id = model.part_of ? subject.foreign_key : "id"
        type = model.part_of ? subject.klass.change_type : model.change_type
        skipped = [ "updated_at", *model.columns_skipped ].map { "'#{it}'" }.join(", ")

        "SELECT '#{model.table_name}', '#{type}:' || #{id}, id, md5((to_jsonb(setup) - ARRAY[#{skipped}])::text) FROM #{model.table_name} AS setup"
      end

      def log
        "SELECT 'changes', array_to_string(places, ' '), id, md5(changes::text) FROM changes"
      end
  end
end

ActionDispatch::Integration::Session.prepend SetupWatch::Requests
ActiveJob::Base.prepend SetupWatch::Jobs
