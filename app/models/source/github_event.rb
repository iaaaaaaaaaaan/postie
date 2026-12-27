# An event of GitHub. Each one that has a sentence of its own is a class in github_event/.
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

  # As in "mina: pull request labeled #418: Charge each invoice once".
  def sentence
    event = [ name, outcome ].compact.join(" ").tr("_", " ")
    with_detail text("sender", "login"), [ event, subject ].compact.join(" ")
  end

  # A comment comes with the issue that it is on, a review with its pull request, and a run with its workflow.
  def page
    others = @fields.keys.first(50) - %w[ repository sender ]
    [ "comment", "review", name, *others, "repository" ].filter_map { |field| text(field, "html_url") }.first
  end

  private
    def action
      @fields["action"] if @fields["action"].is_a?(String)
    end

    # As in "#418: Charge each invoice once".
    def subject
      about = %w[ pull_request issue discussion ].find { |field| text(field, "number") }
      with_detail "##{text(about, "number")}", text(about, "title") if about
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

    # Anybody who has the URL can send anything in any field.
    def value_at(*path)
      path.reduce(@fields) { |value, field| value[field] if value.is_a?(Hash) }
    end
end
