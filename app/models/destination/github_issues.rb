# Issues of one repository on GitHub. https://docs.github.com/en/rest/issues/issues
#
# postie ends what it writes with its marks, in an HTML comment that GitHub does not show. GitHub takes about 80 issues
# and comments a minute, and says in its headers how long to wait.
# https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api
class Destination::GithubIssues < Destination
  include IssueTracker

  API = Rails.configuration.x.destinations.github_api || "https://api.github.com"
  PAGE = 100
  PAGES = 20 # of one look. More than 2,000 new issues since the event are too many to look through.
  SKEW = 1.hour # between the clocks, and for a try that a crash of postie left no trace of
  MARK = /<!-- postie (\h{64}) (\h{64}) -->\s*\z/ # of the issue, and of the delivery that wrote it
  GONE = [ 301, 404, 410 ] # moved to another repository, or deleted

  setup :repository, as: :text, label: "Repository", placeholder: "acme/billing"
  setup :token, as: :password, label: "GitHub token", secret: true, placeholder: "github_pat_…",
    hint: "A fine-grained token for this repository alone, with the repository permission Issues set to Read and write. It needs nothing else."

  validates :repository, format: { with: %r{\A[\w-]+/(?!\.{1,2}\z)[\w.-]+\z}, message: "must be owner/name, like acme/billing" }
  validates :token, format: { with: /\A(?:github_pat_|ghp_)\w{10,}\z/, message: "must start with github_pat_ or ghp_" }

  def self.title = "GitHub Issues"
  def self.who = "GitHub"

  # After a lost answer, the next try looks as far back as this one, whichever event it is of.
  def deliver(message)
    super.tap do |outcome|
      remember message, since: first_try(message) if outcome.is_a?(Destination::Retry) && known_issue(message).nil?
    end
  end

  private
    def act(message)
      follow_up(message) || open_issue(message)
    end

    # Comments on the issue of this value or closes it. Gives nil when there is none, or when someone deleted it.
    def follow_up(message)
      catch :gone do
        issue = known_issue(message)
        found = find_issue(message) if issue.nil? || issue["by"] == own_mark(message)
        issue = found.root if found

        if issue.nil? then nil
        elsif closing?(message) then ask_about request_to_close(issue)
        elsif issue["by"] == own_mark(message) then already(found, "opened #{name_of(issue)}")
        else find_comment(issue, message) || ask_about(request_to_comment(issue, message))
        end
      end
    end

    def open_issue(message)
      remember message, issue: nil
      opened = ask(request_to_open(message))
      issue = { "number" => opened.root["number"], "by" => own_mark(message) }
      remember message, issue:, since: nil

      closing?(message) ? ask(request_to_close(issue)) : opened
    end

    # The newest issues first, until they are older than every try that can have opened this one.
    def find_issue(message)
      since = first_try(message) - SKEW

      1.upto(PAGES) do |page|
        outcome = ask(request_for_list("", since:, page:, state: "all", sort: "created", direction: "desc"), Array)
        issues = outcome.root
        issue = issues.find { it["body"].to_s[MARK, 1] == issue_mark(message) }

        if issue
          root = { "number" => issue["number"], "by" => issue["body"][MARK, 2] }
          remember message, issue: root, since: nil
          return found(outcome, issue).with(root:)
        end
        return if issues.size < PAGE || Time.iso8601(issues.last["created_at"]) < since
        throw :outcome, Destination::Rejected.new(outcome.exchange.with(error: "More issues are newer than this event than postie can look through.")) if page == PAGES
      end
    end

    def find_comment(issue, message)
      1.upto(PAGES) do |page|
        outcome = ask_about(request_for_list("/#{issue["number"]}/comments", since: message.since - SKEW, page:), Array)
        comment = outcome.root.find { it["body"].to_s[MARK, 2] == own_mark(message) }

        return already(found(outcome, comment), "commented on #{name_of(issue)}") if comment
        return if outcome.root.size < PAGE
      end
    end

    # What postie keeps of a list is the one thing that it looked for.
    def found(outcome, thing)
      outcome.with(exchange: outcome.exchange.with(response_body: JSON.generate(thing.slice("number", "html_url", "state"))))
    end

    def first_try(message)
      [ message.since, message.conversation&.root&.dig("since")&.to_time ].compact.min
    end

    def ask_about(request, shape = Hash)
      outcome = ask(request, Object) { |response, _| response.is_a?(Net::HTTPSuccess) || GONE.include?(response.code.to_i) }
      throw :gone if GONE.include?(outcome.exchange.response_code)
      unreadable outcome unless outcome.root.is_a?(shape)
      outcome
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
      headers = { "accept" => "application/vnd.github+json", "authorization" => "Bearer #{token}", "x-github-api-version" => "2022-11-28", "user-agent" => "postie/1.0" }
      headers["content-type"] = "application/json" if body

      Request.new(method, uri_of("#{API}/repos/#{repository}/issues#{path}"), headers, body ? JSON.generate(body) : "")
    end

    # GitHub shows no HTML comment, and edges.js lets no event write one.
    def marked(message)
      "#{message.payload["body"]}\n\n<!-- postie #{issue_mark(message)} #{own_mark(message)} -->"
    end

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
      when 301 then "The repository has another name now, or another owner. Save the name that it has today."
      when 401 then "It does not take this token. It may have expired, or someone revoked it."
      when 403, 429
        if code == 429 || slow_down?(body) then "It asked postie to slow down: it takes about 80 new issues and comments a minute."
        else "The token cannot write issues in this repository. It needs the permission Issues: Read and write."
        end
      when 404 then "This repository does not exist, or the token cannot see it."
      when 410 then "Issues are turned off in this repository."
      when 422 then "It does not take this issue."
      else super
      end
    end

    def done(body)
      commented_on = value_in(body, "html_url").to_s[/(\d+)#issuecomment/, 1]

      if commented_on then "It commented on issue ##{commented_on}."
      elsif value_in(body, "state") == "closed" then "It closed issue ##{value_in(body, "number")}."
      else "It opened issue ##{value_in(body, "number")}."
      end
    end
end
