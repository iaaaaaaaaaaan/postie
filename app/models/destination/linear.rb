# Issues of one team in Linear, over its GraphQL API. https://linear.app/developers/graphql
#
# Linear takes an ID for what it makes, in UUID v4 format, and makes nothing twice under one. postie writes its marks as
# such IDs, so a lost answer can make no second issue, and each try asks for them before it makes anything.
#
# Linear takes 2,500 requests an hour for an API key, as fast as they come. After that, a 429 says how long to wait.
# https://linear.app/developers/rate-limiting
class Destination::Linear < Destination
  include IssueTracker

  API = Rails.configuration.x.destinations.linear_api || "https://api.linear.app"

  LOOK = <<~GRAPHQL.squish
    query Look($team: String!, $issue: ID!, $comment: ID!) {
      teams(first: 1, filter: { key: { eq: $team } }) { nodes { id ...Completed } }
      issues(first: 1, filter: { id: { eq: $issue } }, includeArchived: true) { nodes { id identifier trashed team { ...Completed } } }
      comments(first: 1, filter: { id: { eq: $comment } }, includeArchived: true) { nodes { id } }
    }
    fragment Completed on Team { states(filter: { type: { eq: "completed" } }) { nodes { id position } } }
  GRAPHQL
  OPEN = "mutation Open($input: IssueCreateInput!) { issueCreate(input: $input) { success issue { id identifier url } } }"
  COMMENT = "mutation Comment($input: CommentCreateInput!) { commentCreate(input: $input) { success comment { issue { identifier url } } } }"
  CLOSE = "mutation Close($id: String!, $input: IssueUpdateInput!) { issueUpdate(id: $id, input: $input) { success issue { identifier url } } }"

  PERMISSIONS = "Read, Create and update issues, and Create comments"

  setup :team, as: :text, label: "Team key", placeholder: "ENG",
    hint: "The letters before the number of its issues, as in ENG-123."
  setup :api_key, as: :password, label: "API key", secret: true, placeholder: "lin_api_…",
    hint: "From Settings, Security & access. It needs #{PERMISSIONS}.",
    more: [ "Which teams it has to see", "This team, and each team that its issues may move to. Where the key cannot see an issue, postie opens a new one." ]

  validates :team, format: { with: /\A[A-Z][A-Z0-9]{0,6}\z/, message: "must be a few capital letters, like ENG" }
  validates :api_key, format: { with: /\Alin_api_\w{20,}\z/, message: "must start with lin_api_" }

  def self.title = "Linear"
  def self.who = "Linear"

  private
    Seen = Data.define(:outcome, :team, :id, :issue, :commented)

    def act(message)
      seen = look(message)
      return open_issue(message, seen) if seen.issue.nil?

      remember message, **seen.issue.slice("id", "identifier"), team: seen.team["id"]
      if closing?(message) then ask(request_to_close(seen.issue, completed_in(seen.issue["team"])))
      elsif seen.commented then already(seen.outcome, "commented on #{name_of(seen.issue)}")
      elsif message.conversation.nil? || known(message)["opened"] == [ seen.id, message.id ] then already(seen.outcome, "opened #{name_of(seen.issue)}")
      else ask(request_to_comment(seen.issue, message))
      end
    end

    # What Linear has of this team, of the issue and of the comment, in one request, and the ID that the issue has or gets.
    def look(message, id = issue_id(message))
      outcome = ask(query(LOOK, team:, issue: id, comment: uuid("comment #{message.id}")))
      teams, issues, comments = %w[ teams issues comments ].map { outcome.root.dig("data", it, "nodes") || unreadable(outcome) }
      throw :outcome, Destination::Rejected.new(outcome.exchange.with(error: "No team in Linear has the key #{team}, or the API key cannot see it.")) if teams.empty?

      issue = issues.find { it["id"] == id }
      known_by_old_key = known_elsewhere(message).find { it["team"] == teams.first["id"] } if known(message).empty?
      if known_by_old_key
        remember message, **known_by_old_key
        look(message)
      elsif issue ? issue["trashed"] : id == known(message)["id"] # an ID may never be free again
        look(message, uuid("the issue after #{id}"))
      else
        Seen.new(outcome:, team: teams.first, id:, issue:, commented: comments.any?)
      end
    end

    # Who opens it is kept before its answer comes, since the issue does not tell.
    def open_issue(message, seen)
      remember message, opened: [ seen.id, message.id ]
      opened = ask(request_to_open(message, seen.id, seen.team["id"], completed_in(seen.team)))
      remember message, **opened.root.dig("data", "issueCreate", "issue").slice("id", "identifier"), team: seen.team["id"]

      opened
    end

    def completed_in(team)
      team.dig("states", "nodes").to_a.min_by { it["position"] }&.dig("id")
    end

    def issue_id(message)
      known(message)["id"] || uuid("issue #{message.conversation&.key || message.id} #{home}")
    end

    def uuid(text)
      hex = mark(text)

      "#{hex[0, 8]}-#{hex[8, 4]}-4#{hex[13, 3]}-#{"89ab"[hex[16].hex % 4]}#{hex[17, 3]}-#{hex[20, 12]}"
    end

    # ---------- requests ----------

    # What only Linear knows stands here in words, as a preview shows it.
    def request_to_open(message, id = issue_id(message), team_id = "(the ID of team #{team})", completed = "(the first completed status of #{team})")
      title, description = message.payload.values_at("title", "body")

      query(OPEN, input: { id:, teamId: team_id, title:, description:, stateId: (completed if closing?(message)) }.compact)
    end

    def request_to_follow_up(issue, message)
      closing?(message) ? request_to_close(issue) : request_to_comment(issue, message)
    end

    def request_to_comment(issue, message)
      query(COMMENT, input: { id: uuid("comment #{message.id}"), issueId: issue["id"], body: message.payload["body"] })
    end

    # It takes only a status of the team that has the issue now.
    def request_to_close(issue, completed = "(the first completed status of its team)")
      query(CLOSE, id: issue["id"], input: { stateId: completed })
    end

    def query(query, **variables)
      Request.new("POST", uri_of("#{API}/graphql"), { "content-type" => "application/json", "authorization" => needed(:api_key), "user-agent" => "postie/1.0" }, JSON.generate(query:, variables:))
    end

    def home = needed(:team)
    def place = "Team #{team}"
    def name_of(issue) = issue["identifier"]

    # ---------- answers ----------

    # Linear can answer 200 and still have done nothing. Such a refusal carries its reason along, since its status says nothing.
    def outcome_of(...)
      outcome = super
      return outcome unless outcome.is_a?(Destination::Rejected) && outcome.exchange.response_code == 200

      body = outcome.exchange.response_body
      reason = value_in(body, "errors", 0, "message").presence || "It gave no reason."
      reason = "#{reason.chomp(".")}. The API key needs #{PERMISSIONS}." if forbidden?(body)
      outcome.with(exchange: outcome.exchange.with(error: "Linear made nothing of this. #{reason}".truncate(300)))
    end

    def accepts?(response, body)
      made = value_in(body, "data").to_h.values.filter_map { it["success"].to_s.presence if it.is_a?(Hash) }

      super && (made.include?("true") || (made.empty? && value_in(body, "errors").blank?))
    end

    def busy?(response, body)
      super || value_in(body, "errors", 0, "extensions", "code") == "RATELIMITED"
    end

    # https://github.com/linear/linear/blob/master/packages/sdk/src/error.ts
    def forbidden?(body)
      value_in(body, "errors", 0, "extensions", "type") == "forbidden"
    end

    def secrets = [ api_key ]

    def meaning(code, body)
      return "The API key may not do this. It needs #{PERMISSIONS}." if code == 403 || forbidden?(body)

      case code
      when 200..299 then done(body)
      when 401 then "It does not take this API key. It may be cut short, or someone revoked it."
      else super
      end
    end

    def fault(code, body)
      if forbidden?(body) then :credential
      elsif code == 200 && value_in(body, "errors") then :message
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
