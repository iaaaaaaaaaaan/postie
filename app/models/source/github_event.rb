# What happened on GitHub, as a webhook of it tells: what kind of event it is, a sentence that a person reads in a chat, and the
# page that it is about. The sentence says no more than the webhook does.
# https://docs.github.com/en/webhooks/webhook-events-and-payloads
class Source::GithubEvent
  FAILED = %w[ failure startup_failure timed_out ]
  REVIEWED = { "approved" => "approved", "changes_requested" => "asked for changes in" }
  MOST_COMMITS = 2048 # GitHub lists no more of a push.

  delegate :headers, :fields, to: :@webhook

  def initialize(webhook)
    @webhook = webhook
  end

  # As in "pull_request · merged". GitHub calls that closed, and a workflow that failed completed. A push of a tag is a kind of its own,
  # since a release tells of it too.
  def kind = [ event, done ]

  def sentence
    case kind
    in "ping", _ then "#{who} connected GitHub#{" for #{organization}" if organization && !repository}"
    in "push", _ then push
    in "pull_request", "opened" | "closed" | "reopened" | "merged" then "#{who} #{done} #{"draft " if done == "opened" && dig("pull_request", "draft") == true}pull request #{subject}"
    in "issues", "opened" | "closed" | "reopened" then "#{who} #{done} issue #{subject}"
    in "issue_comment", "created" then said "#{who} commented#{text("issue", "number")&.then { " on ##{it}" }}", own_words
    in "pull_request_review", "submitted" then "#{who} #{REVIEWED.fetch(text("review", "state"), "reviewed")} pull request #{subject}"
    in "release", "published" then "#{who} released #{text("release", "name") || text("release", "tag_name")}"
    in "workflow_run", "failed" then said "#{text("workflow_run", "name") || "A workflow"} failed#{branch_of_run}", text("workflow_run", "display_title")
    else said text("sender", "login"), [ *kind.compact.map { it.tr("_", " ") }, subject ].compact.join(" ")
    end
  end

  # A comment comes with the issue that it is on, a review with its pull request, and a run with its workflow.
  def page
    if event == "push" then (commits.one? ? text("head_commit", "url") : text("compare")) unless done == "deleted"
    else [ "comment", "review", event, *(fields.keys.first(50) - %w[ repository sender ]), "repository" ].filter_map { text(it, "html_url") }.first
    end
  end

  private
    def event = headers["x-github-event"]

    def done
      if event == "pull_request" && action == "closed" && dig("pull_request", "merged") == true then "merged"
      elsif event == "workflow_run" && action == "completed" && text("workflow_run", "conclusion").in?(FAILED) then "failed"
      elsif event == "push" && fields["deleted"] == true then "deleted"
      elsif event == "push" && tag? then "tag"
      else action
      end
    end

    def action = (fields["action"] if fields["action"].is_a?(String))
    def tag? = text("ref").to_s.start_with?("refs/tags/")
    def who = text("sender", "login") || "Somebody"
    def repository = text("repository", "full_name")
    def organization = text("organization", "login")
    def commits = Array.wrap(fields["commits"])

    # Anybody who has the URL can send anything in these fields, also 25 MB of it.
    def dig(*path) = path.reduce(fields) { |value, key| value[key] if value.is_a?(Hash) }
    def text(*path) = dig(*path).then { it.to_s.first(Source::Kind::READ).presence if it.is_a?(String) || it.is_a?(Integer) }

    def said(what, words) = [ what, words ].compact.join(": ")

    # "#418: Charge each invoice once"
    def subject
      about = %w[ pull_request issue discussion ].find { text it, "number" }
      said "##{text about, "number"}", text(about, "title") if about
    end

    def push
      thing, name = tag? ? "tag" : "branch", text("ref").to_s.sub(%r{\Arefs/(heads|tags)/}, "")

      if done == "deleted" then "#{who} deleted the #{thing} #{name}"
      elsif tag? then "#{who} pushed the tag #{name}"
      elsif commits.empty? && fields["created"] == true then "#{who} created the branch #{name}"
      else
        many = " #{"at least " if commits.size == MOST_COMMITS}#{commits.size} commits" if commits.many?
        said "#{who} #{fields["forced"] == true ? "force-pushed" : "pushed"}#{many}#{" to #{name}" if name.present?}", Source::Kind.first_line(text("head_commit", "message"))
      end
    end

    # Without what the comment quotes, which are the words of somebody else, and what only a bot reads.
    def own_words
      text("comment", "body").to_s.gsub(/<!--.*?-->/m, "").each_line.map(&:strip).find { it.present? && !it.start_with?(">") }
    end

    # GitHub writes the branch of a fork as mina:main, and it has the name of one here.
    def branch_of_run
      branch, home = text("workflow_run", "head_branch"), text("workflow_run", "head_repository", "full_name")
      " on #{"#{home.split("/").first}:" if home && home != repository}#{branch}" if branch
    end
end
