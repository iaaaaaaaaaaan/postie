require "json"

# The issues of a team, as Linear's GraphQL API keeps them. It knows only the queries of postie, by their names. The ID
# of a deleted issue stays taken.
class FakeLinear
  attr_reader :issues

  def initialize(team: "ENG")
    @team = team
    @issues = []
    @limit = Mutex.new
  end

  # The status and the body of an answer, for the body of a request.
  def answer(body)
    @limit.synchronize { [ 200, respond(body["query"][/\A\w+ (\w+)/, 1], body["variables"]) ] }
  end

  def comments = issues.flat_map { it[:comments] }

  private
    def respond(name, variables)
      case name
      when "Look"
        teams = variables["team"] == @team ? [ { id: "team-1", states: { nodes: [ { id: "state-shipped", position: 5 }, { id: "state-done", position: 3 } ] } } ] : []
        { data: { teams: { nodes: teams }, issues: { nodes: issues.select { it[:id] == variables["issue"] && !it[:deleted] }.map { it.slice(:id, :identifier) } }, comments: { nodes: comments.select { it[:id] == variables["comment"] }.map { it.slice(:id) } } } }
      when "Open" then open(variables["input"])
      when "Comment"
        issue = issues.find { it[:id] == variables["input"]["issueId"] } or return fault("Entity not found: Issue")
        return fault("conflict on insert of Comment") if comments.any? { it[:id] == variables["input"]["id"] }
        issue[:comments] << { id: variables["input"]["id"], body: variables["input"]["body"] }
        { data: { commentCreate: { success: true, comment: { issue: shown(issue) } } } }
      when "Close"
        issue = issues.find { it[:id] == variables["id"] } or return fault("Entity not found: Issue")
        issue[:state] = variables["input"]["stateId"]
        { data: { issueUpdate: { success: true, issue: shown(issue) } } }
      end
    end

    def open(input)
      return fault("conflict on insert of Issue") if issues.any? { it[:id] == input["id"] }

      issue = { id: input["id"], identifier: "#{@team}-#{12 + issues.size}", title: input["title"], body: input["description"], state: input["stateId"], comments: [] }.tap { issues << it }
      { data: { issueCreate: { success: true, issue: { id: issue[:id], **shown(issue) } } } }
    end

    def shown(issue) = { identifier: issue[:identifier], url: "https://linear.app/acme/issue/#{issue[:identifier]}" }
    def fault(message) = { data: nil, errors: [ { message:, extensions: { code: "INPUT_ERROR" } } ] }
end
