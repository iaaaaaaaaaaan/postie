require "test_helper"

# What fails here asks whoever adds a table, a column or a field where it belongs in the change log.
class RecordedTest < ActiveSupport::TestCase
  NO_SETUP = {
    "changes" => "the log itself",
    "events" => "what came in",
    "refused_requests" => "what came in",
    "url_checks" => "what came in",
    "deliveries" => "what went out",
    "attempts" => "what went out",
    "conversations" => "what went out",
    "sessions" => "who is signed in"
  }

  setup { Rails.application.eager_load! }

  test "every table is in the change log, or is no setup" do
    tables = ApplicationRecord.connection.tables - %w[ schema_migrations ar_internal_metadata ]

    assert_equal tables.sort, (SetupWatch.models.map(&:table_name) + NO_SETUP.keys).sort
  end

  test "every column of the setup is shown, hidden or skipped in the change log, and is in one of them only" do
    columns = SetupWatch.models.to_h { [ it.name, (it.column_names - Recorded::OWN_COLUMNS).sort ] }
    said = SetupWatch.models.to_h { [ it.name, (it.columns_shown + it.columns_hidden + it.columns_skipped).sort ] }

    assert_equal columns, said, "each model says it in records_changes"
  end

  test "the change log shows no column that is encrypted, or that postie keeps out of its own log" do
    filtered = ->(name) { ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(name => "shown")[name] != "shown" }

    secret = SetupWatch.models.flat_map do |model|
      model.columns_shown.select { model.type_for_attribute(it).is_a?(ActiveRecord::Encryption::EncryptedAttributeType) || filtered[it] }.map { "#{model}##{it}" }
    end

    assert_equal [ "User#email_address" ], secret, "the page Users shows the address, and nothing else that is filtered"
  end

  test "each thing has words for being added, changed and deleted" do
    SetupWatch.models.reject(&:part_of).each do |model|
      %w[ created updated deleted ].each do |action|
        assert_equal %i[ did done ], I18n.t(action, scope: [ :changes, model.change_type ]).keys, "#{model} #{action}"
      end
    end
  end

  test "a request that changes the setup behind the change log fails its test" do
    error = assert_raises(Minitest::Assertion) { SetupWatch.over { Source.where(name: "shop").update_all(name: "store") } }
    assert_match "source:#{sources(:shop).id}", error.message

    SetupWatch.over { sources(:shop).update!(name: "market") }
    assert_raises(Minitest::Assertion) { SetupWatch.over { Source.where(name: "market").delete_all } }
  end
end
