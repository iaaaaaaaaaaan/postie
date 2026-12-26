require "test_helper"

class Source::GithubEventTest < ActiveSupport::TestCase
  URL = "https://github.com/acme/shop"
  PULL = { number: 418, title: "Charge each invoice once", html_url: "#{URL}/pull/418", merged: false }
  ISSUE = { number: 51, title: "The invoice mail arrives twice", html_url: "#{URL}/issues/51" }
  COMMIT = { message: "Round prices\r\n\r\nThe total was a cent off.", url: "#{URL}/commit/12885d" }
  PUSH = { ref: "refs/heads/main", created: false, deleted: false, forced: false, compare: "#{URL}/compare/a...b", commits: [ COMMIT ], head_commit: COMMIT }
  RUN = { name: "CI", conclusion: "failure", head_branch: "main", display_title: "Round prices", html_url: "#{URL}/actions/runs/9", head_repository: { full_name: "acme/shop" } }
  COMMENT = { body: "Does it also cover a refund?\n\nI think so.", html_url: "#{URL}/pull/418#issuecomment-1" }
  REVIEW = { state: "approved", html_url: "#{URL}/pull/418#pullrequestreview-1" }
  RELEASE = { name: "", tag_name: "v1.4.0", html_url: "#{URL}/releases/tag/v1.4.0" }

  EXAMPLES = {
    [ "ping", {} ] => [ "ping", "mina connected GitHub", URL ],

    [ "push", PUSH ] => [ "push", "mina pushed to main: Round prices", COMMIT[:url] ],
    [ "push", { **PUSH, commits: [ COMMIT ] * 7 } ] => [ "push", "mina pushed 7 commits to main: Round prices", PUSH[:compare] ],
    [ "push", { **PUSH, commits: [ COMMIT ] * 2048 } ] => [ "push", "mina pushed at least 2048 commits to main: Round prices", PUSH[:compare] ],
    [ "push", { **PUSH, ref: "refs/heads/fix/heads/refs", forced: true, commits: [] } ] => [ "push", "mina force-pushed to fix/heads/refs: Round prices", PUSH[:compare] ],
    [ "push", { **PUSH, ref: "refs/heads/lock", created: true, commits: [] } ] => [ "push", "mina created the branch lock", PUSH[:compare] ],
    [ "push", { **PUSH, ref: "refs/tags/v1.4.0", created: true, commits: [] } ] => [ "push · tag", "mina pushed the tag v1.4.0", PUSH[:compare] ],
    [ "push", { **PUSH, ref: nil } ] => [ "push", "mina pushed: Round prices", COMMIT[:url] ],
    [ "push", { **PUSH, ref: "refs/heads/lock", deleted: true, commits: [], head_commit: nil } ] => [ "push · deleted", "mina deleted the branch lock", nil ],
    [ "push", { **PUSH, ref: "refs/tags/v1.4.0", deleted: true, commits: [], head_commit: nil } ] => [ "push · deleted", "mina deleted the tag v1.4.0", nil ],

    [ "pull_request", { action: "opened", pull_request: PULL } ] => [ "pull_request · opened", "mina opened pull request #418: Charge each invoice once", PULL[:html_url] ],
    [ "pull_request", { action: "opened", pull_request: { **PULL, draft: true } } ] => [ "pull_request · opened", "mina opened draft pull request #418: Charge each invoice once", PULL[:html_url] ],
    [ "pull_request", { action: "reopened", pull_request: PULL } ] => [ "pull_request · reopened", "mina reopened pull request #418: Charge each invoice once", PULL[:html_url] ],
    [ "pull_request", { action: "closed", pull_request: PULL } ] => [ "pull_request · closed", "mina closed pull request #418: Charge each invoice once", PULL[:html_url] ],
    [ "pull_request", { action: "closed", pull_request: { **PULL, merged: true } } ] => [ "pull_request · merged", "mina merged pull request #418: Charge each invoice once", PULL[:html_url] ],
    [ "pull_request", { action: "closed", pull_request: { **PULL, merged: "yes" } } ] => [ "pull_request · closed", "mina closed pull request #418: Charge each invoice once", PULL[:html_url] ],
    [ "pull_request", { action: "opened", pull_request: { **PULL, title: "Charge \u202eonce\u2066 #5" } } ] => [ "pull_request · opened", "mina opened pull request #418: Charge once #5", PULL[:html_url] ],
    [ "pull_request", { action: "labeled", pull_request: { **PULL, merged: true }, label: { name: "urgent" } } ] => [ "pull_request · labeled", "mina: pull request labeled #418: Charge each invoice once", PULL[:html_url] ],

    [ "issues", { action: "opened", issue: ISSUE } ] => [ "issues · opened", "mina opened issue #51: The invoice mail arrives twice", ISSUE[:html_url] ],
    [ "issues", { action: "closed", issue: ISSUE } ] => [ "issues · closed", "mina closed issue #51: The invoice mail arrives twice", ISSUE[:html_url] ],
    [ "issues", { action: "reopened", issue: ISSUE } ] => [ "issues · reopened", "mina reopened issue #51: The invoice mail arrives twice", ISSUE[:html_url] ],
    [ "issue_comment", { action: "created", issue: ISSUE, comment: COMMENT } ] => [ "issue_comment · created", "mina commented on #51: Does it also cover a refund?", COMMENT[:html_url] ],
    [ "issue_comment", { action: "created", issue: ISSUE, comment: { **COMMENT, body: "<!-- a bot\nreads this -->\n> Does it?\r\n>\r\n\r\nIt does.\r\n" } } ] => [ "issue_comment · created", "mina commented on #51: It does.", COMMENT[:html_url] ],
    [ "issue_comment", { action: "created", issue: ISSUE, comment: { **COMMENT, body: "> Does it?" } } ] => [ "issue_comment · created", "mina commented on #51", COMMENT[:html_url] ],

    [ "issue_comment", { action: "created", comment: COMMENT } ] => [ "issue_comment · created", "mina commented: Does it also cover a refund?", COMMENT[:html_url] ],

    [ "pull_request_review", { action: "submitted", pull_request: PULL, review: REVIEW } ] => [ "pull_request_review · submitted", "mina approved pull request #418: Charge each invoice once", REVIEW[:html_url] ],
    [ "pull_request_review", { action: "submitted", pull_request: PULL, review: { **REVIEW, state: "changes_requested" } } ] => [ "pull_request_review · submitted", "mina asked for changes in pull request #418: Charge each invoice once", REVIEW[:html_url] ],
    [ "pull_request_review", { action: "submitted", pull_request: PULL, review: { **REVIEW, state: "commented" } } ] => [ "pull_request_review · submitted", "mina reviewed pull request #418: Charge each invoice once", REVIEW[:html_url] ],

    [ "release", { action: "published", release: RELEASE } ] => [ "release · published", "mina released v1.4.0", RELEASE[:html_url] ],
    [ "release", { action: "published", release: { **RELEASE, name: "Spring" } } ] => [ "release · published", "mina released Spring", RELEASE[:html_url] ],

    [ "workflow_run", { action: "completed", workflow: { html_url: "#{URL}/blob/main/ci.yml" }, workflow_run: RUN } ] => [ "workflow_run · failed", "CI failed on main: Round prices", RUN[:html_url] ],
    [ "workflow_run", { action: "completed", workflow_run: { **RUN, conclusion: "timed_out", name: "", head_branch: nil } } ] => [ "workflow_run · failed", "A workflow failed: Round prices", RUN[:html_url] ],
    [ "workflow_run", { action: "completed", workflow_run: { **RUN, head_repository: { full_name: "jun/shop" } } } ] => [ "workflow_run · failed", "CI failed on jun:main: Round prices", RUN[:html_url] ],
    [ "workflow_run", { action: "completed", workflow_run: { **RUN, conclusion: "startup_failure" } } ] => [ "workflow_run · failed", "CI failed on main: Round prices", RUN[:html_url] ],
    [ "workflow_run", { action: "completed", workflow_run: { **RUN, conclusion: "cancelled" } } ] => [ "workflow_run · completed", "mina: workflow run completed", RUN[:html_url] ],

    [ "deployment", { action: "created", deployment: { id: 1 } } ] => [ "deployment · created", "mina: deployment created", URL ]
  }

  EXAMPLES.each_with_index do |((event, fields), (kind, what, link)), number|
    test "#{number + 1}. a webhook tells: #{what.truncate(80)}" do
      assert_equal [ kind, { what:, link: } ], told(event, { **fields, repository: { full_name: "acme/shop", html_url: URL }, sender: { login: "mina" } })
    end
  end

  test "the first message of a new connection is for the kinds that say it in words of their own, but for what a release or a merge tells already" do
    own = EXAMPLES.values.reject { |_, what, _| what.start_with?("mina: ") }.map(&:first).uniq - [ "push · deleted", "push · tag" ]

    assert_equal own.sort, Transform.starter("slack", "github")["steps"].first["rules"].sole["right"].sort
  end

  test "an event of an organization has no repository, and one of GitHub itself no sender" do
    assert_equal [ "ping", { what: "mina connected GitHub for acme", link: nil } ], told("ping", { sender: { login: "mina" }, organization: { login: "acme" } })
    assert_equal [ "security_advisory · published", { what: "security advisory published", link: nil } ], told("security_advisory", { action: "published" })
  end

  # Anybody who has the URL can send anything.
  test "whatever a webhook has where a text belongs, there is an event" do
    names = %w[ ping push pull_request issues issue_comment pull_request_review release workflow_run deployment ]
    odd = [ nil, true, 1, "a", "\0", "refs/tags/", [], [ {} ], {}, { "full_name" => 1, "number" => [], "title" => {}, "html_url" => "javascript:alert(1)", "url" => "https://e\0.example.com", "login" => nil, "merged" => "yes" } ]
    fields = %w[ action ref created deleted forced commits head_commit compare pull_request issue comment review release workflow_run repository sender ]
    random = Random.new(20261227)

    1_000.times do
      body = fields.to_h { [ it, (it == "action" ? %w[ opened closed created submitted published completed ] : odd).sample(random:) ] }
      kind, told = told(names.sample(random:), body)

      assert_match(/\A\S[^\0\n]*\z/, told[:what], body.inspect)
      assert_nil told[:link], body.inspect
      assert_predicate kind, :present?
    end
  end

  test "a comment of many megabytes does not keep its sender waiting, or lose the event" do
    _, told = told("issue_comment", { action: "created", issue: ISSUE, comment: { body: "<!--" * 9_000_000 }, sender: { login: "mina" } })

    assert_match(/\Amina commented on #51: (<!--)+/, told[:what])
  end

  private
    def told(event, body)
      webhook = Webhook.new(headers: { "x-github-event" => event }, body: body.to_json)
      Source::Kind.of(webhook).then { [ it.topic(webhook), it.tells(webhook) ] }
    end
end
