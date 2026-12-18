require "test_helpers/fake_endpoint"

module EndpointTestHelper
  extend ActiveSupport::Concern

  included do
    teardown { @endpoints&.each(&:stop) }
  end

  private
    def start_endpoint(&answer)
      FakeEndpoint.new(&answer).tap { |endpoint| (@endpoints ||= []) << endpoint }
    end

    def forward(**config)
      Destination::Http.create!(name: "billing", **config)
    end

    # As the public libraries check these headers: the key is the base64 after the prefix.
    def signed?(request, secret)
      key = Base64.decode64(secret.delete_prefix("whsec_"))
      content = request.headers.values_at("webhook-id", "webhook-timestamp").push(request.body.b).join(".")

      request.headers["webhook-signature"].split.include?("v1,#{Base64.strict_encode64(OpenSSL::HMAC.digest("SHA256", key, content))}")
    end
end
