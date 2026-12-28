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
        said = told.map(&:second)
        unsaid = changed.reject { |_, thing, row| said.intersect?([ thing, *ends_of(row) ]) }

        return if unsaid.empty?

        raise Minitest::Assertion, "The setup changed, and the change log does not say so: #{unsaid.map(&:second).uniq.to_sentence}. " \
          "Change it through a save, or skip the column in records_changes when it is no setup."
      end

      # A connection goes along with either end, and the line of that names it.
      def ends_of(row)
        [ "Source:#{row["source_id"]}", "Destination:#{row["destination_id"]}" ]
      end

      # Each row of the setup and of the log, with the thing that it is about.
      def rows
        Rails.application.eager_load!
        [ *models.flat_map { |model| rows_of(model) }, *log ]
      end

      def rows_of(model)
        select_all_from(model.table_name).map do |row|
          [ model.table_name, "#{model.name}:#{row["id"]}", row.except("updated_at", *model.columns_skipped) ]
        end
      end

      def log
        select_all_from("changes").map { |row| [ "changes", row.values_at("subject_type", "subject_id").join(":"), row ] }
      end

      # No test counts or logs a query of the schema.
      def select_all_from(table)
        ApplicationRecord.with_connection { |connection| connection.select_all("SELECT * FROM #{table}", "SCHEMA").to_a }
      end
  end
end

ActionDispatch::Integration::Session.prepend SetupWatch::Requests
ActiveJob::Base.prepend SetupWatch::Jobs
