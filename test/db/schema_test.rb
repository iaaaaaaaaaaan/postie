require "test_helper"

class SchemaTest < ActiveSupport::TestCase
  # That one is as Rails' authentication generator wrote it, and User deletes its sessions with `dependent: :destroy`.
  test "every foreign key says what happens on delete, but for the one of sessions" do
    silent = foreign_keys.reject(&:on_delete)

    assert_equal [ %w[ sessions users ] ], silent.map { [ it.from_table, it.to_table ] }
  end

  test "nothing goes with the table of projects when a migration copies it and drops the old one" do
    of_projects = foreign_keys.select { |key| key.to_table == "projects" }

    assert_equal [ :restrict ], of_projects.map(&:on_delete).uniq, of_projects.map(&:from_table).to_sentence
  end

  private
    def foreign_keys
      connection = ApplicationRecord.connection
      connection.tables.flat_map { |table| connection.foreign_keys(table) }
    end
end
