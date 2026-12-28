require "test_helper"
require "fugit"

class RecurringTest < ActiveSupport::TestCase
  setup { @development, @production = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).values_at("development", "production") }

  test "each task does something that exists, at a time that Solid Queue can read" do
    @production.each_value do |task|
      owner, name = task["command"]&.match(/\A([\w:]+)\.(\w+)/)&.captures || [ task["class"], "perform_later" ]

      assert_respond_to owner.constantize, name
      assert_instance_of Fugit::Cron, Fugit.parse(task["schedule"], multi: :fail)
    end
  end

  test "production has every task that development has" do
    assert_operator @production, :>=, @development
  end

  test "the queue recovers lost deliveries every minute, and lost confirmations every 5 minutes" do
    assert_equal({ "command" => "Delivery.recover", "schedule" => "every minute" }, @production["recover_deliveries"])
    assert_equal({ "command" => "UrlCheck.recover", "schedule" => "every 5 minutes" }, @production["recover_url_checks"])
  end
end
