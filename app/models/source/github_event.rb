# https://docs.github.com/en/webhooks/webhook-events-and-payloads
class Source::GithubEvent
  include Webhook::Excerpt

  KINDS = {
    "issue_comment" => IssueComment,
    "issues" => Issues,
    "ping" => Ping,
    "pull_request" => PullRequest,
    "pull_request_review" => PullRequestReview,
    "push" => Push,
    "release" => Release,
    "workflow_run" => WorkflowRun
  }

  def self.of(webhook)
    kind = KINDS.fetch(webhook.headers["x-github-event"], self)
    kind.new(webhook)
  end

  attr_reader :name

  def initialize(webhook)
    @name = webhook.headers["x-github-event"]
    @fields = webhook.fields
  end

  def outcome
    action
  end

  def sentence
    with_detail text("sender", "login"), [ name_and_outcome, number_and_title ].compact.join(" ")
  end

  def page
    fields_most_specific_first.filter_map { |field| text(field, "html_url") }.first
  end

  private
    def action
      @fields["action"] if @fields["action"].is_a?(String)
    end

    def name_and_outcome
      [ name, outcome ].compact.join(" ").tr("_", " ")
    end

    def number_and_title
      about = %w[ pull_request issue discussion ].find { |field| text(field, "number") }
      with_detail "##{text(about, "number")}", text(about, "title") if about
    end

    def fields_most_specific_first
      others = @fields.keys.first(50) - %w[ repository sender ]
      [ "comment", "review", name, *others, "repository" ]
    end

    def with_detail(sentence, detail)
      [ sentence, detail ].compact.join(": ")
    end

    def sender
      text("sender", "login") || "Somebody"
    end

    def repository
      text("repository", "full_name")
    end

    def text(*path)
      value = value_at(*path)
      start_of(value.to_s).presence if value.is_a?(String) || value.is_a?(Integer)
    end

    def value_at(*path)
      path.reduce(@fields) { |value, field| value[field] if value.is_a?(Hash) }
    end
end
