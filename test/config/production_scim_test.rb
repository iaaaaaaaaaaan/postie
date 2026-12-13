require "test_helper"
require "test_helpers/production_boot"

class ProductionScimTest < ActiveSupport::TestCase
  include ProductionBoot

  SCRIPT = <<~'RUBY'
    browser = Rack::MockRequest.new(Rails.application)
    puts [ "a-scim-token", "a-wrong-token" ].map { |token|
      browser.get("https://postie.example.com/scim/v2/ServiceProviderConfig", "HTTP_AUTHORIZATION" => "Bearer #{token}").status
    }.to_json
  RUBY

  test "SCIM takes the token in the credentials" do
    assert_equal [ 200, 401 ], statuses(scim: { token: "a-scim-token" })
  end

  [ nil, " " ].each do |token|
    test "SCIM is off when the token in the credentials is #{token.inspect}" do
      assert_equal [ 401, 401 ], statuses(scim: { token: })
    end
  end

  private
    def statuses(credentials)
      output, status = boot(SCRIPT, credentials:)
      assert status.success?, output

      JSON.parse(output.lines.last)
    end
end
