require "test_helper"
require "open3"

class MigrationsTest < ActiveSupport::TestCase
  MIGRATE = <<~RUBY
    ActiveRecord::Base.logger = Logger.new($stdout)
    ActiveRecord::MigrationContext.new("db/migrate").up
  RUBY

  # Rails copies a table to change it and drops the old one, and all rows that cascade from it go with that.
  test "no migration drops a table" do
    Dir.mktmpdir do |directory|
      variables = { "DATABASE_URL" => "sqlite3:#{directory}/new.sqlite3" }
      output, status = Open3.capture2e(variables, "bin/rails", "runner", MIGRATE)

      assert_predicate status, :success?, output
      assert_includes output, 'CREATE TABLE "sources"'
      assert_empty output.scan(/DROP TABLE[\w" ]*/i)
    end
  end
end
