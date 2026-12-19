require "test_helpers/endpoint_test_helper"

module AwsTestHelper
  extend ActiveSupport::Concern
  include EndpointTestHelper

  SECRET = "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY"
  ACCESS_KEY = { access_key_id: "AKIAIOSFODNN7EXAMPLE", secret_access_key: SECRET }

  private
    # Whether a request as it arrived has the signature that AWS would make of it, step by step.
    # https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_sigv-create-signed-request.html
    def signed_with?(secret, request)
      request.headers["authorization"] =~ %r{\AAWS4-HMAC-SHA256 Credential=[^/]+/(\d{8})/([^/]+)/([^/]+)/aws4_request, SignedHeaders=([^,]+), Signature=(\h{64})\z} or return false
      date, region, service, names, signature = $~.captures

      path, query = request.path.split("?", 2)
      headers = names.split(";").map { |name| "#{name}:#{request.headers.fetch(name).squish}\n" }.join
      canonical = [ request.method, path, query, headers, names, Digest::SHA256.hexdigest(request.body) ].join("\n")
      text = [ "AWS4-HMAC-SHA256", request.headers["x-amz-date"], "#{date}/#{region}/#{service}/aws4_request", Digest::SHA256.hexdigest(canonical) ].join("\n")
      key = [ date, region, service, "aws4_request" ].reduce("AWS4#{secret}") { |key, part| OpenSSL::HMAC.digest("SHA256", key, part) }

      signature == OpenSSL::HMAC.hexdigest("SHA256", key, text)
    end

    def scope_of(request) = request.headers["authorization"][%r{Credential=([^,]+)}, 1].split("/").then { |key, _, region, service| [ key, region, service ] }

    def a_message(payload, id: "postie-7", event: events(:push)) = Destination::Message.new(id:, payload:, event:)
end
