# https://docs.github.com/en/webhooks/webhook-events-and-payloads#delivery-headers
# https://docs.github.com/en/webhooks/using-webhooks/creating-webhooks#creating-a-repository-webhook
class Source::Kind::Github < Source::Kind
  def title
    "GitHub"
  end

  def setup
    "In a repository on GitHub, open Settings, then Webhooks, and click Add webhook."
  end

  def form
    Form.new(
      url: "Payload URL",
      secret: "Secret",
      choice: "Let me select individual events",
      events: [
        "Issue comments",
        "Issues",
        "Pull request reviews",
        "Pull requests",
        "Pushes",
        "Releases",
        "Workflow runs"
      ]
    )
  end

  def signature
    Source::GithubSignature
  end

  def secret_hint
    "In GitHub, paste it as the Secret of the webhook."
  end

  def sends?(webhook)
    webhook.headers.key?("x-github-event")
  end

  def sample
    commit = sample_commit

    Sample.new(
      name: "A GitHub push",
      headers: { "x-github-event" => "push", "x-github-delivery" => SecureRandom.uuid },
      payload: {
        ref: "refs/heads/main",
        repository: { full_name: "octocat/hello-world", html_url: "https://github.com/octocat/hello-world" },
        pusher: { name: "octocat" },
        sender: { login: "octocat" },
        compare: "https://github.com/octocat/hello-world/compare",
        commits: [ commit ],
        head_commit: commit
      }
    )
  end

  private
    def delivery_id_header
      "x-github-delivery"
    end

    def names(webhook)
      event = event_of(webhook)
      [ event.name, event.outcome ]
    end

    def sentence(webhook)
      event_of(webhook).sentence
    end

    def page(webhook)
      event_of(webhook).page
    end

    def event_of(webhook)
      Source::GithubEvent.of(webhook)
    end

    def sample_commit
      {
        id: SecureRandom.hex(20),
        message: "Retry failed deliveries with backoff",
        url: "https://github.com/octocat/hello-world/commits",
        author: { name: "octocat" }
      }
    end
end
