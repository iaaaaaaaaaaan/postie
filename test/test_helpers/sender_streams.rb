# Webhooks as GitHub sends them, with what varies between two of the same topic: a null or an empty list
# where there is nothing to tell, and a key that is left out. Each gives the headers and the payload of one webhook.
module SenderStreams
  USERS = %w[ octocat hubot monalisa renée-müller ]

  # https://docs.github.com/en/webhooks/webhook-events-and-payloads
  def github(random, only: nil)
    user = ->(login = USERS.sample(random:)) { { login:, id: login.sum, html_url: "https://github.com/#{login}", type: "User", site_admin: false } }
    event, action = [ [ "push" ], [ "push" ], %w[ pull_request opened ], %w[ pull_request closed ], %w[ pull_request review_requested ], %w[ issue_comment created ], %w[ star created ] ].select { only.nil? || it == only }.sample(random:)
    commit = -> { { id: random.hex(20), message: "Fix the parser", author: { name: "Octo Cat", email: "octo@example.com", username: ("octocat" if random.rand < 0.7) }.compact, added: [], modified: [ "app.rb" ] } }

    payload =
      case event
      when "push"
        deleted = random.rand < 0.1
        commits = deleted ? [] : Array.new(random.rand(1..4)) { commit.call }
        { ref: "refs/heads/main", before: random.hex(20), created: false, deleted:, base_ref: nil, pusher: { name: "octocat", email: "octo@example.com" }, commits:, head_commit: commits.last }
      when "pull_request"
        merged = action == "closed" && random.rand < 0.8
        reviewer = { requested_reviewer: user.call } if random.rand < 0.6
        {
          action:, number: random.rand(1..900), **(action == "review_requested" ? reviewer || { requested_team: { name: "Platform", slug: "platform" } } : {}),
          pull_request: {
            title: "Update the README", body: ("Closes #4" if random.rand < 0.6), user: user.call, merged:, merged_by: (user.call if merged), merged_at: ("2026-12-18T10:00:00Z" if merged),
            assignee: (user.call if random.rand < 0.2), milestone: ({ title: "v2", number: 2 } if random.rand < 0.1), labels: random.rand < 0.5 ? [ { name: "bug", color: "d73a4a" } ] : [], auto_merge: nil, draft: false
          }
        }
      when "issue_comment"
        { action:, issue: { number: 7, title: "It fails", **(random.rand < 0.4 ? { pull_request: { url: "https://api.github.com/repos/octocat/hello-world/pulls/7" } } : {}) }, comment: { body: "Same here", user: user.call } }
      else { action:, starred_at: "2026-12-18T10:00:00Z" }
      end

    installation = { installation: { id: 2, node_id: "MDIz" } } if random.rand < 0.5
    [ { "x-github-event" => event, "x-github-delivery" => random.uuid }, { **payload, repository: { name: "hello-world", full_name: "octocat/hello-world" }, sender: user.call, organization: { login: "octo-org", id: 6811672 }, **installation.to_h } ]
  end

  # Stores some of these, half a minute apart, the last of them a minute ago. The block can change one.
  def stream_to(source, size, random:, every: 30, **options)
    webhooks = Array.new(size) { |n| github(random, **options).then { |headers, payload| [ headers, (block_given? ? yield(payload, n) : payload) ] } }
    last = Time.current - 1.minute

    Event.insert_all!(webhooks.each_with_index.map { |(headers, payload), n|
      at, webhook = last - (size - 1 - n) * every, Webhook.new(headers: { "content-type" => "application/json", **headers }, body: payload.to_json)
      kind = Source::Kind.of(webhook)
      { source_id: source.id, headers: webhook.headers, body: webhook.body, topic: kind.topic(webhook), **kind.tells(webhook), created_at: at, updated_at: at }
    }).pluck("id")
  end
end
