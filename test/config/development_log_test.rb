require "test_helper"
require "open3"

class DevelopmentLogTest < ActiveSupport::TestCase
  test "the SQL log of development has no value that the log filter names" do
    database = ActiveRecord::Base.connection_db_config.configuration_hash
    url = "postgresql://#{database.values_at(:username, :password).join(":")}@#{database.values_at(:host, :port).join(":")}/#{database[:database]}"
    script = 'ActiveRecord::Base.logger = Logger.new($stdout); Delivery.where(last_error: "a-secret").load'

    output, status = Open3.capture2e({ "RAILS_ENV" => "development", "DATABASE_URL" => url }, RbConfig.ruby, "bin/rails", "runner", script, chdir: Rails.root.to_s)

    assert status.success?, output
    assert_match(/Delivery Load .*\["last_error", "\[FILTERED\]"\]/, output)
    assert_no_match "a-secret", output
  end
end
