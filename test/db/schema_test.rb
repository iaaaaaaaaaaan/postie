require "test_helper"

class SchemaTest < ActiveSupport::TestCase
  # That one is as Rails' authentication generator wrote it, and User deletes its sessions with `dependent: :destroy`.
  test "every foreign key says what happens on delete, but for the one of sessions" do
    connection = ApplicationRecord.connection
    silent = connection.tables.flat_map { connection.foreign_keys(it) }.reject(&:on_delete)

    assert_equal [ %w[ sessions users ] ], silent.map { [ it.from_table, it.to_table ] }
  end
end
