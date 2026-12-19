require "json"

# The issues of some teams, as Linear's GraphQL API keeps them. It knows only the queries of postie, by their names. An
# issue keeps its ID when it moves to another team or goes to the trash, and that ID stays taken after it is deleted.
class FakeLinear
  attr_reader :issues, :teams

  def initialize
    @teams = { "ENG" => "team-1", "OPS" => "team-2" }
    @issues = []
    @limit = Mutex.new
  end

  # The status and the body of an answer, for the body of a request.
  def answer(body)
    @limit.synchronize { [ 200, respond(body["query"][/\A\w+ (\w+)/, 1], body["variables"]) ] }
  end

  def comments = issues.flat_map { it[:comments] }

  def move(issue, key)
    issue.merge!(team: teams.fetch(key), identifier: "#{key}-1", state: nil)
  end

  private
    # Also what it has of an issue that is gone, since the schema says that the trash is a part of the archive.
    def respond(name, variables)
      case name
      when "Look"
        { data: {
          teams: { nodes: teams.filter_map { |key, id| { id:, **statuses(id) } if key == variables["team"] } },
          issues: { nodes: issues.select { it[:id] == variables["issue"] && !it[:deleted] }.map { { **it.slice(:id, :identifier, :trashed), team: statuses(it[:team]) } } },
          comments: { nodes: comments.select { it[:id] == variables["comment"] }.map { it.slice(:id) } }
        } }
      when "Open" then open(variables["input"])
      when "Comment"
        issue = issues.find { it[:id] == variables["input"]["issueId"] } or return fault("Entity not found: Issue")
        return fault("conflict on insert of Comment") if comments.any? { it[:id] == variables["input"]["id"] }
        issue[:comments] << { id: variables["input"]["id"], body: variables["input"]["body"] }
        { data: { commentCreate: { success: true, comment: { issue: shown(issue) } } } }
      when "Close"
        issue = issues.find { it[:id] == variables["id"] } or return fault("Entity not found: Issue")
        return fault("The status is not of the team of the issue") unless variables["input"]["stateId"].start_with?(issue[:team])
        issue[:state] = variables["input"]["stateId"]
        { data: { issueUpdate: { success: true, issue: shown(issue) } } }
      end
    end

    def open(input)
      return fault("conflict on insert of Issue") if issues.any? { it[:id] == input["id"] }

      issue = { id: input["id"], team: input["teamId"], identifier: "#{teams.key(input["teamId"])}-#{12 + issues.size}", title: input["title"], body: input["description"], state: input["stateId"], comments: [] }.tap { issues << it }
      { data: { issueCreate: { success: true, issue: { id: issue[:id], **shown(issue) } } } }
    end

    def statuses(team) = { states: { nodes: [ { id: "#{team}-shipped", position: 5 }, { id: "#{team}-done", position: 3 } ] } }
    def shown(issue) = { identifier: issue[:identifier], url: "https://linear.app/acme/issue/#{issue[:identifier]}" }
    def fault(message) = { data: nil, errors: [ { message:, extensions: { code: "INPUT_ERROR" } } ] }
end
