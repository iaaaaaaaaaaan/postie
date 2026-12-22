# Issues of one repository on GitHub. https://docs.github.com/en/rest/issues/issues
#
# postie ends what it writes with two marks, of the issue and of the delivery that wrote it. They are on a line of their
# own, in an HTML comment that GitHub does not show, and a person can write more text under it.
class Destination::GithubIssues < Destination
  include IssueTracker

  API = Rails.configuration.x.destinations.github_api || "https://api.github.com"
  PAGE = 100
  PAGES = 20 # of one look. More than 2,000 new issues or comments since the event are too many to look through.
  SKEW = 1.hour # between the clocks, and for a try that a crash of postie left no trace of
  NOT_THERE = [ 301, 404, 410 ] # the issue moved or someone deleted it, or the same holds for the whole repository

  setup :repository, as: :text, label: "Repository", placeholder: "acme/billing"
  setup :token, as: :password, label: "GitHub token", secret: true, placeholder: "github_pat_…",
    hint: "A fine-grained token for this repository alone, with the repository permission Issues set to Read and write. It needs nothing else."

  validates :repository, format: { with: %r{\A[\w-]+/(?!\.{1,2}\z)[\w.-]+\z}, message: "must be owner/name, like acme/billing" }
  validates :token, format: { with: /\A(?:github_pat_|ghp_)\w{10,}\z/, message: "must start with github_pat_ or ghp_" }

  def self.title = "GitHub Issues"
  def self.who = "GitHub"

  # "Wait at least one second between each request" that writes, and send them one after the other:
  # https://docs.github.com/en/rest/using-the-rest-api/best-practices-for-using-the-rest-api
  # Over its limit of 500 issues and comments an hour, GitHub says in its headers how long to wait.
  # https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api
  def rate = 1

  # After a lost answer, the next try looks as far back as this one, whichever event it is of.
  def deliver(message)
    super.tap { |outcome| remember message, since: first_try(message) if outcome.is_a?(Destination::Retry) }
  end

  private
    Seen = Data.define(:outcome, :issue)

    def act(message)
      seen = look_at_known_issue(message) || find_issue(message) or return open_issue(message)
      remember message, **seen.issue, since: nil

      if closing?(message) then ask(request_to_close(seen.issue))
      elsif seen.issue["by"] == own_mark(message) then already(seen.outcome, "opened #{name_of(seen.issue)}")
      else find_comment(seen.issue, message) || ask(request_to_comment(seen.issue, message))
      end
    end

    # The issue that postie knows, when it is there. A repository with a new name has the issues that postie knows by the
    # old one. The ID of an issue tells it from one with its number in another repository.
    def look_at_known_issue(message)
      Array.wrap(known_issue(message) || known_elsewhere(message)).each do |issue|
        next unless issue["id"]

        outcome = ask(request("GET", "/#{issue["number"]}")) { |response, _| response.is_a?(Net::HTTPSuccess) || NOT_THERE.include?(response.code.to_i) }
        return Seen.new(outcome:, issue: issue.slice("number", "id", "by")) if outcome.root["id"] == issue["id"]
      end
      nil
    end

    def open_issue(message)
      opened = ask(request_to_open(message))
      issue = { **opened.root.slice("number", "id"), "by" => own_mark(message) }
      remember message, **issue, since: nil

      closing?(message) ? ask(request_to_close(issue)) : opened
    end

    # The newest issues first, until they are older than every try that can have opened this one.
    def find_issue(message)
      since = first_try(message) - SKEW
      mark = /^<!-- postie #{issue_mark(message)} (\h{64}) -->/

      1.upto(PAGES) do |page|
        outcome = ask(request_for_list("", since:, page:, state: "all", sort: "created", direction: "desc"), Array)
        issue = outcome.root.find { it["body"].to_s.match?(mark) }

        return Seen.new(outcome: with_answer(outcome, issue), issue: { **issue.slice("number", "id"), "by" => issue["body"][mark, 1] }) if issue
        return if outcome.root.size < PAGE || Time.iso8601(outcome.root.last["created_at"]) < since
        too_many "issues", outcome if page == PAGES
      end
    end

    def find_comment(issue, message)
      mark = /^<!-- postie \h{64} #{own_mark(message)} -->/

      1.upto(PAGES) do |page|
        outcome = ask(request_for_list("/#{issue["number"]}/comments", since: message.since - SKEW, page:), Array)
        comment = outcome.root.find { it["body"].to_s.match?(mark) }

        return already(with_answer(outcome, comment), "commented on #{name_of(issue)}") if comment
        return if outcome.root.size < PAGE
        too_many "comments", outcome if page == PAGES
      end
    end

    # What an earlier try made can be further on, so postie makes nothing.
    def too_many(things, outcome)
      throw :outcome, Destination::Rejected.new(outcome.exchange.with(error: "More #{things} are newer than this event than postie can look through."))
    end

    def first_try(message)
      [ message.since, known(message)["since"]&.to_time ].compact.min
    end

    # An answer has the text of the whole issue, or of a hundred. postie keeps what says which issue it is.
    def ask(...)
      super.then { it.root.is_a?(Hash) ? with_answer(it, it.root) : it }
    end

    def with_answer(outcome, thing)
      outcome.with(exchange: outcome.exchange.with(response_body: JSON.generate(thing.slice("number", "html_url", "state"))))
    end

    # ---------- requests ----------

    def request_for_list(path, since:, **query)
      request("GET", "#{path}?#{{ since: since.utc.iso8601, per_page: PAGE, **query }.to_query}")
    end

    def request_to_open(message)
      request("POST", "", { **message.payload.slice("title", "labels"), body: marked(message) })
    end

    def request_to_follow_up(issue, message)
      closing?(message) ? request_to_close(issue) : request_to_comment(issue, message)
    end

    def request_to_comment(issue, message)
      request("POST", "/#{issue["number"]}/comments", { body: marked(message) })
    end

    def request_to_close(issue)
      request("PATCH", "/#{issue["number"]}", { state: "closed", state_reason: "completed" })
    end

    def request(method, path, body = nil)
      headers = { "accept" => "application/vnd.github+json", "authorization" => "Bearer #{needed(:token)}", "x-github-api-version" => "2022-11-28", "user-agent" => "postie/1.0" }
      headers["content-type"] = "application/json" if body

      Request.new(method, uri_of("#{API}/repos/#{repository}/issues#{path}"), headers, body ? JSON.generate(body) : "")
    end

    # GitHub shows no HTML comment, and edges.js lets no event write one.
    def marked(message)
      "#{message.payload["body"]}\n\n<!-- postie #{issue_mark(message)} #{own_mark(message)} -->"
    end

    def home = needed(:repository).downcase
    def place = repository
    def name_of(issue) = "##{issue["number"]}"

    # ---------- answers ----------

    # GitHub answers 403 both when a token may not do this and when it did too much.
    def busy?(response, body)
      super || (response.is_a?(Net::HTTPForbidden) && (response["retry-after"].present? || response["x-ratelimit-remaining"] == "0" || slow_down?(body)))
    end

    def slow_down?(body)
      value_in(body, "message").to_s.match?(/rate limit/i)
    end

    def wait_for(response, body)
      resets_in = response["x-ratelimit-reset"].to_i - Time.current.to_i if response["x-ratelimit-remaining"] == "0"

      super || [ resets_in || 60, 1 ].max.seconds
    end

    def secrets = [ token ]

    def meaning(code, body)
      case code
      when 200..299 then done(body)
      when 301 then "The repository has another name now, or another owner. Save the name that it has today, and postie goes on with the same issues."
      when 401 then "It does not take this token. It may have expired, or someone revoked it."
      when 403, 429 then code == 429 || slow_down?(body) ? "It asked postie to slow down: it takes about 80 new issues and comments a minute." : refusal(value_in(body, "message").to_s)
      when 404 then "This repository does not exist, or the token cannot see it or write to it."
      when 410 then "Issues are turned off in this repository."
      when 422 then "#{[ "It does not take this issue", faults(body) ].compact_blank.join(": ").chomp(".")}."
      else super
      end
    end

    def fault(code, body)
      code == 403 && value_in(body, "message").to_s.match?(/archived/i) ? :setup : super
    end

    def refusal(message)
      case message
      when /archived/i then "The repository is archived, so nobody can write in it."
      when "", /not accessible by/i then "The token cannot write issues in this repository. It needs the permission Issues: Read and write."
      else "It says: #{message.truncate(200).chomp(".")}."
      end
    end

    # https://docs.github.com/en/rest/using-the-rest-api/troubleshooting-the-rest-api#validation-failed
    def faults(body)
      faults = Array.wrap(value_in(body, "errors")).map do |fault|
        fault.is_a?(Hash) ? fault["message"].presence || "#{fault["field"] || fault["resource"]}: #{fault["code"].to_s.tr("_", " ")}" : fault.to_s
      end
      (faults.presence || [ value_in(body, "message").to_s ]).first(5).to_sentence.truncate(300)
    end

    def done(body)
      commented_on = value_in(body, "html_url").to_s[/(\d+)#issuecomment/, 1]
      number = value_in(body, "number")

      if commented_on then "It commented on issue ##{commented_on}."
      elsif number then "It #{value_in(body, "state") == "closed" ? "closed" : "opened"} issue ##{number}."
      end
    end
end
