# Issues of one team in Linear, over its GraphQL API. https://linear.app/developers/graphql
#
# Linear takes an ID for what it makes, in UUID v4 format, and makes nothing twice under one. postie writes its marks as
# such IDs, so a lost answer can make no second issue, and each try asks for them before it makes anything.
#
# Linear takes 2,500 requests an hour for an API key. A 429 says how long to wait.
# https://linear.app/developers/rate-limiting
class Destination::Linear < Destination
  include IssueTracker

  API = Rails.configuration.x.destinations.linear_api || "https://api.linear.app"

  LOOK = <<~GRAPHQL.squish
    query Look($team: String!, $issue: ID!, $comment: ID!) {
      teams(filter: { key: { eq: $team } }) { nodes { id states(filter: { type: { eq: "completed" } }) { nodes { id position } } } }
      issues(filter: { id: { eq: $issue } }, includeArchived: true) { nodes { id identifier } }
      comments(filter: { id: { eq: $comment } }, includeArchived: true) { nodes { id } }
    }
  GRAPHQL
  OPEN = "mutation Open($input: IssueCreateInput!) { issueCreate(input: $input) { success issue { id identifier url } } }"
  COMMENT = "mutation Comment($input: CommentCreateInput!) { commentCreate(input: $input) { success comment { issue { identifier url } } } }"
  CLOSE = "mutation Close($id: String!, $input: IssueUpdateInput!) { issueUpdate(id: $id, input: $input) { success issue { identifier url } } }"

  setup :team, as: :text, label: "Team key", placeholder: "ENG",
    hint: "The letters before the number of its issues, as in ENG-123."
  setup :api_key, as: :password, label: "API key", secret: true, placeholder: "lin_api_…",
    hint: "From Settings, Security & access. It needs Read, Create and update issues, and Create comments, for this team alone."

  validates :team, format: { with: /\A[A-Z][A-Z0-9]{0,6}\z/, message: "must be a few capital letters, like ENG" }
  validates :api_key, format: { with: /\Alin_api_\w{20,}\z/, message: "must start with lin_api_" }

  def self.title = "Linear"
  def self.who = "Linear"

  private
    Seen = Data.define(:outcome, :team, :completed, :issue, :commented)

    def act(message)
      seen = look(message)
      if seen.issue.nil? && known_issue(message) # someone deleted it, and its ID may never be free again
        remember message, issue: nil, instead_of: known_issue(message)["id"]
        seen = look(message)
      end
      return open_issue(message, seen) if seen.issue.nil?

      remember message, issue: seen.issue
      if closing?(message) then ask(request_to_close(seen.issue, seen.completed))
      elsif seen.commented then already(seen.outcome, "commented on #{name_of(seen.issue)}")
      elsif opened_by?(message) then already(seen.outcome, "opened #{name_of(seen.issue)}")
      else ask(request_to_comment(seen.issue, message))
      end
    end

    # What Linear has of this team, of the issue and of the comment, in one request.
    def look(message)
      outcome = ask(query(LOOK, team:, issue: issue_id(message), comment: uuid("comment #{message.id}")))
      teams, issues, comments = %w[ teams issues comments ].map { outcome.root.dig("data", it, "nodes") || unreadable(outcome) }
      throw :outcome, Destination::Rejected.new(outcome.exchange.with(error: "No team in Linear has the key #{team}, or the API key cannot see it.")) if teams.empty?

      completed = teams.first.dig("states", "nodes").min_by { it["position"] }
      Seen.new(outcome:, team: teams.first["id"], completed: completed&.dig("id"), issue: issues.first, commented: comments.any?)
    end

    # Who opens it is kept before its answer comes, since the issue does not tell.
    def open_issue(message, seen)
      remember message, opened_by: message.id
      opened = ask(request_to_open(message, seen.team, seen.completed))
      remember message, issue: opened.root.dig("data", "issueCreate", "issue").slice("id", "identifier")

      opened
    end

    def opened_by?(message)
      message.conversation.nil? || message.conversation.root.to_h["opened_by"] == message.id
    end

    def issue_id(message)
      known_issue(message)&.dig("id") || uuid([ "issue", message.conversation&.key || message.id, message.conversation&.root&.dig("instead_of") ].compact.join(" "))
    end

    def uuid(text)
      hex = mark(text)

      "#{hex[0, 8]}-#{hex[8, 4]}-4#{hex[13, 3]}-#{"89ab"[hex[16].hex % 4]}#{hex[17, 3]}-#{hex[20, 12]}"
    end

    # ---------- requests ----------

    # What only Linear knows stands here in words, as a preview shows it.
    def request_to_open(message, team_id = "(the ID of team #{team})", completed = "(the first completed status of #{team})")
      title, description = message.payload.values_at("title", "body")

      query(OPEN, input: { id: issue_id(message), teamId: team_id, title:, description:, stateId: (completed if closing?(message)) }.compact)
    end

    def request_to_follow_up(issue, message)
      closing?(message) ? request_to_close(issue) : request_to_comment(issue, message)
    end

    def request_to_comment(issue, message)
      query(COMMENT, input: { id: uuid("comment #{message.id}"), issueId: issue["id"], body: message.payload["body"] })
    end

    def request_to_close(issue, completed = "(the first completed status of #{team})")
      query(CLOSE, id: issue["id"], input: { stateId: completed })
    end

    def query(query, **variables)
      Request.new("POST", uri_of("#{API}/graphql"), { "content-type" => "application/json", "authorization" => api_key, "user-agent" => "postie/1.0" }, JSON.generate(query:, variables:))
    end

    def place = "Team #{team}"
    def name_of(issue) = issue["identifier"]

    # ---------- answers ----------

    # Linear can answer 200 and still have done nothing. Such a refusal carries its reason along, since its status says nothing.
    def outcome_of(...)
      outcome = super
      return outcome unless outcome.is_a?(Destination::Rejected) && outcome.exchange.response_code == 200

      reason = value_in(outcome.exchange.response_body, "errors", 0, "message").presence || "It gave no reason."
      outcome.with(exchange: outcome.exchange.with(error: "Linear made nothing of this. #{reason}".truncate(300)))
    end

    def accepts?(response, body)
      made = value_in(body, "data").to_h.values.filter_map { it["success"].to_s.presence if it.is_a?(Hash) }

      super && (made.include?("true") || (made.empty? && value_in(body, "errors").blank?))
    end

    def busy?(response, body)
      super || value_in(body, "errors", 0, "extensions", "code") == "RATELIMITED"
    end

    def secrets = [ api_key ]

    def meaning(code, body)
      case code
      when 200..299 then done(body)
      when 401 then "It does not take this API key. It may be cut short, or someone revoked it."
      when 403 then "The API key may not do this. It needs Read, Create and update issues, and Create comments."
      else super
      end
    end

    def done(body)
      { "issueCreate" => [ "opened", "issue" ], "commentCreate" => [ "commented on", "comment", "issue" ], "issueUpdate" => [ "closed", "issue" ] }.each do |mutation, (verb, *path)|
        issue = value_in(body, "data", mutation, *path, "identifier")
        return "It #{verb} #{issue}." if issue
      end
      nil
    end
end
