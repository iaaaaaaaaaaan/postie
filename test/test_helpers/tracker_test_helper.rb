require "test_helpers/endpoint_test_helper"
require "test_helpers/fake_github"
require "test_helpers/fake_linear"

# GitHub and Linear on this machine. @lost is how many of the next answers get lost, after the tracker did what it was
# asked, and @refuse can answer a request instead of the tracker, which then does nothing.
module TrackerTestHelper
  extend ActiveSupport::Concern
  include EndpointTestHelper

  GITHUB_TOKEN = "github_pat_11ACMEsecret00"
  LINEAR_KEY = "lin_api_secretsecretsecret00"

  included do
    setup do
      @github, @linear, @lost = FakeGithub.new, FakeLinear.new, 0
      @tracker = start_endpoint { |request| answer_to(request) }
      @github_api, @linear_api = Destination::GithubIssues::API, Destination::Linear::API
      use_api Destination::GithubIssues, @tracker.url
      use_api Destination::Linear, @tracker.url
    end

    teardown do
      use_api Destination::GithubIssues, @github_api
      use_api Destination::Linear, @linear_api
    end
  end

  private
    def use_api(kind, url)
      silence_warnings { kind.const_set(:API, url) }
    end

    def answer_to(request)
      refusal = @refuse&.call(request) and return refusal

      path, query = request.path.split("?", 2)
      body = JSON.parse(request.body) if request.body.present?
      status, answer = path == "/graphql" ? @linear.answer(body) : @github.answer(request.method, path, Rack::Utils.parse_query(query), body)
      writes = path == "/graphql" ? body["query"].start_with?("mutation") : request.method != "GET"
      if writes && @lost.positive?
        @lost -= 1
        return [ 502, {}, [ "lost" ] ]
      end

      [ status, {}, [ answer.to_json ] ]
    end

    def github_issues(**setup) = Destination::GithubIssues.create!(name: "Billing issues", repository: "acme/billing", token: GITHUB_TOKEN, **setup)
    def linear(**setup) = Destination::Linear.create!(name: "Engineering", team: "ENG", api_key: LINEAR_KEY, **setup)

    # One issue for each "id" of an event, closed when the event says so.
    def issue_flow
      { "mode" => "javascript", "code" => "return { title: `Dispute ${body.id}`, body: body.text || 'Nothing said', key: body.id, state: body.state }" }
    end

    def requests_to_tracker
      Array.new(@tracker.requests.size) { @tracker.requests.pop }
    end
end
