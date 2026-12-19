require "json"
require "time"

# The issues of some repositories, as GitHub's REST API keeps and lists them. https://docs.github.com/en/rest/issues
class FakeGithub
  PATH = %r{\A/repos/(?<repository>[^/]+/[^/]+)/issues(?:/(?<number>\d+))?(?<comments>/comments)?\z}

  attr_reader :issues
  attr_writer :off # whether Issues are turned off

  def initialize
    @issues, @names = [], {}
    @limit = Mutex.new
  end

  # The status and the body of an answer, for the method, the path, the query and the body of a request.
  def answer(method, path, query, body)
    @limit.synchronize { respond(method, PATH.match(path), query, body) }
  end

  def comments = issues.flat_map { it[:comments] }

  # The old name then points to the repository, until another repository takes it.
  def rename(old, new)
    @names[old] = new
    issues.each { it[:repository] = new if it[:repository] == old }
  end

  private
    def respond(method, place, query, body)
      repository = place[:repository].downcase
      return [ 301, { message: "Moved Permanently" } ] if @names[repository]

      here = issues.select { it[:repository] == repository }
      issue = here.find { it[:number] == place[:number].to_i }

      # With Issues off, GitHub still lists none of them.
      return [ 410, { message: "Issues are disabled for this repo" } ] if @off && !(method == "GET" && place[:number].nil?)
      return [ 404, { message: "Not Found" } ] if place[:number] && issue.nil?
      return [ 410, { message: "This issue was deleted" } ] if issue&.dig(:deleted)
      return [ 301, { message: "Moved Permanently" } ] if issue&.dig(:moved)

      case [ method, place[:number] && :one, place[:comments] && :comments ]
      in [ "GET", nil, nil ] then [ 200, @off ? [] : page(here.reject { it[:deleted] || it[:moved] }.reverse, query).map { shown(it) } ]
      in [ "GET", :one, nil ] then [ 200, shown(issue) ]
      in [ "POST", nil, nil ] then [ 201, shown(open(repository, here, body)) ]
      in [ "PATCH", :one, nil ] then [ 200, shown(issue.merge!(state: body["state"])) ]
      in [ "GET", :one, :comments ] then [ 200, page(issue[:comments], query) ]
      in [ "POST", :one, :comments ] then [ 201, comment(issue, body) ]
      end
    end

    def open(repository, here, body)
      { id: 9_000 + issues.size, repository:, number: 214 + here.size, title: body["title"], body: body["body"], labels: body["labels"].to_a, state: "open", comments: [], created_at: Time.now.utc.iso8601 }.tap { issues << it }
    end

    def comment(issue, body)
      { id: issues.sum { it[:comments].size } + 1, body: body["body"], created_at: Time.now.utc.iso8601 }
        .tap { it[:html_url] = "#{url(issue)}#issuecomment-#{it[:id]}" }.tap { issue[:comments] << it }
    end

    def page(list, query)
      size = query.fetch("per_page", 30).to_i

      list.select { it[:created_at] >= query.fetch("since", "") }.drop(size * (query.fetch("page", 1).to_i - 1)).first(size)
    end

    def shown(issue) = issue.except(:repository).merge(html_url: url(issue), comments: issue[:comments].size)
    def url(issue) = "https://github.com/#{issue[:repository]}/issues/#{issue[:number]}"
end
