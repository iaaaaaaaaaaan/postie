require "test_helper"

# What fails here asks whoever adds a table, a column or a field where it belongs in the change log.
class RecordedTest < ActiveSupport::TestCase
  NO_SETUP = {
    "changes" => "the log itself",
    "events" => "what came in",
    "refused_requests" => "what came in",
    "retired_credentials" => "a part of a source, whose log says when an old URL or secret stops",
    "url_checks" => "what came in",
    "deliveries" => "what went out",
    "attempts" => "what went out",
    "alerts" => "what goes out",
    "causes" => "what went out",
    "cause_checks" => "what went out",
    "sessions" => "who is signed in",
    "lost_fields" => "what came in, until a person closes it",
    "connection_versions" => "what the message of a connection was, which its page keeps, and the log says when it changed",
    "memberships" => "who is in a project, which its log says of the user",
    "drafts" => "what a person makes of a connection, which changes nothing until they save it"
  }

  setup { Rails.application.eager_load! }

  test "every table is in the change log, or is no setup" do
    tables = ApplicationRecord.connection.tables - %w[ schema_migrations ar_internal_metadata ]

    assert_equal tables.sort, (SetupWatch.models.map(&:table_name) + NO_SETUP.keys).sort
  end

  test "of all that a person types, the change log keeps only names, which every page shows" do
    typed = columns_kept.select { |model, column| makes_up?(model, column) }

    assert_equal [ [ Destination, "name" ], [ Project, "name" ], [ Source, "name" ], [ User, "email_address" ] ], typed.sort_by(&:to_s)
  end

  test "the change log keeps no value that is encrypted, or that postie keeps out of its own log" do
    secret = columns_kept.select { |model, column| encrypted?(model, column) || filtered?(column) }

    assert_equal [ [ User, "email_address" ] ], secret, "the page Users shows the address"
  end

  test "a request that changes the setup behind the change log fails its test" do
    error = assert_raises(Minitest::Assertion) { SetupWatch.over { Source.where(name: "shop").update_all(name: "store") } }
    assert_match "Source:#{sources(:shop).id}", error.message

    SetupWatch.over { sources(:shop).update!(name: "market") }
    assert_raises(Minitest::Assertion) { SetupWatch.over { Source.where(name: "market").delete_all } }
  end

  private
    def columns_kept
      SetupWatch.models.flat_map do |model|
        (model.columns_undone + model.columns_shown).map { |column| [ model, column ] }
      end
    end

    # A text that is in no list, so there can be anything in it.
    def makes_up?(model, column)
      lists = model.validators_on(column).grep(ActiveModel::Validations::InclusionValidator)
      model.type_for_attribute(column).cast("canary") == "canary" && lists.none?
    end

    def encrypted?(model, column)
      model.type_for_attribute(column).is_a?(ActiveRecord::Encryption::EncryptedAttributeType)
    end

    def filtered?(column)
      filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
      filter.filter(column => "shown")[column] != "shown"
    end
end
