require "test_helpers/fake_slack"

module SlackTestHelper
  extend ActiveSupport::Concern

  included do
    teardown { @slacks&.each(&:stop) }
  end

  private
    def start_slack(&answer)
      FakeSlack.new(&answer).tap { |slack| (@slacks ||= []) << slack }
    end

    def connect(source, url, transform: sending("Hello"))
      destination = Destination::Slack.create!(name: "deploys", webhook_url: url)

      Connection.create!(source:, destination:, transform:)
    end

    def texts_sent_to(slack)
      Array.new(slack.messages.size) { slack.messages.pop.fetch("text") }
    end
end
