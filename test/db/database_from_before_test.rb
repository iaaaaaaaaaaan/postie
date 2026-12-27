require "test_helper"
require "open3"

class DatabaseFromBeforeTest < ActiveSupport::TestCase
  test "postie says in words what to do with a database from before its schema, and leaves it alone" do
    Dir.mktmpdir do |directory|
      database = SQLite3::Database.new("#{directory}/before.sqlite3")
      database.execute_batch <<~SQL
        CREATE TABLE schema_migrations (version varchar PRIMARY KEY);
        INSERT INTO schema_migrations VALUES ('20261227160000');
        CREATE TABLE sources (id integer PRIMARY KEY, name varchar);
        INSERT INTO sources (name) VALUES ('github');
      SQL

      variables = { "DATABASE_URL" => "sqlite3:#{directory}/before.sqlite3" }
      output, status = Open3.capture2e(variables, "bin/rails", "db:prepare")

      assert_not status.success?
      assert_includes output, "bin/setup --reset deletes it and makes a new one."
      assert_no_match(/\.rb:\d+/, output)
      assert_equal [ [ "github" ] ], database.execute("SELECT name FROM sources")
    end
  end
end
