require "test_helper"
require "fugit"

class RecurringTest < ActiveSupport::TestCase
  %w[ development production ].each do |environment|
    test "the queue recovers lost deliveries every 5 minutes in #{environment}" do
      task = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).dig(environment, "recover_deliveries")

      assert_equal "Delivery.recover", task["command"]
      assert_equal "0,5,10,15,20,25,30,35,40,45,50,55 * * * *", Fugit.parse(task["schedule"], multi: :fail).to_cron_s
    end

    test "the queue looks at the watched URLs that are due every minute in #{environment}" do
      task = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).dig(environment, "look_at_watches")

      assert_equal "Watch.look_at_due", task["command"]
      assert_equal "* * * * *", Fugit.parse(task["schedule"], multi: :fail).to_cron_s
    end

    test "the queue deletes old refused requests every hour in #{environment}" do
      task = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).dig(environment, "expire_refused_requests")

      assert_equal "RefusedRequest.expire", task["command"]
      assert_equal "42 * * * *", Fugit.parse(task["schedule"], multi: :fail).to_cron_s
    end

    test "the queue deletes old URLs and secrets that stopped working every hour in #{environment}" do
      task = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).dig(environment, "expire_retired_credentials")

      assert_equal "RetiredCredential.expire", task["command"]
      assert_equal "47 * * * *", Fugit.parse(task["schedule"], multi: :fail).to_cron_s
    end

    test "the queue deletes old events every hour in #{environment}" do
      task = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).dig(environment, "expire_events")

      assert_equal "Event.expire", task["command"]
      assert_equal "57 * * * *", Fugit.parse(task["schedule"], multi: :fail).to_cron_s
    end

    test "the queue judges the shapes of new events every minute in #{environment}" do
      task = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).dig(environment, "judge_shapes")

      assert_equal "JudgeShapesJob", task["class"]
      assert_equal "* * * * *", Fugit.parse(task["schedule"], multi: :fail).to_cron_s
    end

    test "the queue finishes every deletion that is due, and keeps the change log small, in #{environment}" do
      tasks = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).fetch(environment)

      assert_equal [ "Change.finish_deletions", "Change.expire" ], tasks.values_at("finish_deletions", "expire_changes").map { it["command"] }
      assert_equal [ "* * * * *", "52 * * * *" ], tasks.values_at("finish_deletions", "expire_changes").map { Fugit.parse(it["schedule"], multi: :fail).to_cron_s }
    end
  end
end
