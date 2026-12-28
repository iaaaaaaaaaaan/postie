require "test_helper"
require "test_helpers/production_boot"

class ProductionLinksTest < ActiveSupport::TestCase
  include ProductionBoot

  SCRIPT = "puts Rails.application.routes.url_helpers.event_url(1, 7)"

  [ "https://postie.example.com", "http://localhost:8080" ].each do |base_url|
    test "a link from outside a request leads to #{base_url}" do
      output, status = boot(SCRIPT, { "BASE_URL" => base_url })

      assert status.success?, output
      assert_equal "#{base_url}/projects/1/events/7", output.lines.last.chomp
    end
  end

  [ nil, "", "postie.example.com", "https:/postie.example.com", "ftp://postie.example.com" ].each do |base_url|
    test "postie does not start when BASE_URL is #{base_url.inspect}" do
      output, status = boot(SCRIPT, { "BASE_URL" => base_url })

      assert_not status.success?
      assert_match "BASE_URL", output
    end
  end

  test "the build of the image starts without BASE_URL" do
    output, status = boot(SCRIPT, BUILD)

    assert status.success?, output
  end

  test "postie does not start without BASE_URL when SECRET_KEY_BASE_DUMMY is empty" do
    output, status = boot(SCRIPT, { **BUILD, "SECRET_KEY_BASE_DUMMY" => "" })

    assert_not status.success?
    assert_match "BASE_URL", output
  end
end
