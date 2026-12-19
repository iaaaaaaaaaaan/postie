require "test_helper"

class Shape::MoveTest < ActiveSupport::TestCase
  # A body as it was, the body after it, and where each field that left went.
  {
    "an object with another name" => [ { sender: { login: "octocat", id: 1 } }, { actor: { login: "hubot", id: 7 } }, { "sender" => "actor", "sender.login" => "actor.login", "sender.id" => "actor.id" } ],
    "another name for the same value" => [ { total_price: "96.00" }, { current_total_price: "96.00" }, { "total_price" => "current_total_price" } ],
    "the same name in other letters" => [ { user: { firstName: "Ana" } }, { user: { first_name: "Ben" } }, { "user.firstName" => "user.first_name" } ],
    "a longer way to the same name" => [
      { invoice: { subscription: "sub_1" } }, { invoice: { parent: { subscription_details: { subscription: "sub_2" } } } }, { "invoice.subscription" => "invoice.parent.subscription_details.subscription" }
    ],
    "an object with another name in each item" => [
      { commits: [ { author: { name: "Ana", email: "ana@example.com" } } ] }, { commits: [ { committer: { name: "Ben", email: "ben@example.com" } } ] },
      { "commits.*.author" => "commits.*.committer", "commits.*.author.name" => "commits.*.committer.name", "commits.*.author.email" => "commits.*.committer.email" }
    ],
    "into a list" => [ { object: { ends_at: 5 } }, { object: { items: [ { ends_at: 6 } ] } }, { "object.ends_at" => "object.items.*.ends_at" } ],
    "two objects that fit, and one with the old values" => [ { sender: { login: "octocat" } }, { actor: { login: "octocat" }, owner: { login: "hubot" } }, { "sender" => "actor", "sender.login" => "actor.login" } ],
    "two objects that fit as well" => [ { sender: { login: "octocat" } }, { actor: { login: "hubot" }, owner: { login: "monalisa" } }, {} ],
    "two fields that became one" => [ { first_name: "Ana", last_name: "Torres" }, { name: "Ana Torres" }, {} ],
    "two fields with the value of one" => [ { owner: "octocat", author: "octocat" }, { user: "octocat" }, {} ],
    "a field that came by chance" => [ { title: "Fix the parser" }, { locale: "en-US" }, {} ],
    "a name that changed with the value" => [ { user: { login: "octocat" } }, { user: { username: "hubot" } }, {} ],
    "another object with a common name" => [ { user: { name: "Ana", email: "ana@example.com" } }, { team: { name: "Platform", slug: "platform" } }, {} ],
    "a small value that many fields have" => [ { draft: true, count: 1 }, { locked: true, size: 1 }, {} ],
    "a value of another type" => [ { ends_at: 12 }, { period: { ends_at: "12 May" } }, {} ],
    "nothing new" => [ { sender: { login: "octocat" } }, {}, {} ],
    "out of each item" => [ { commits: [ { sha: "abc123" } ] }, { commits: [ {} ], sha: "abc123" }, {} ]
  }.each do |name, (before, after, moves)|
    test "#{name} gives #{moves.any? ? moves.map { |from, to| "#{from} in #{to}" }.to_sentence : "nothing to offer"}" do
      before, after = [ before, after ].map { |body| Shape::Fields.of({ body: body.as_json }) }
      left, arrived = before.paths - after.paths, after.paths - before.paths
      gone = left.index_with { Shape::Judge::Gone.new(last: 1, since: 2, since_at: Time.current, arrived:) }

      assert_equal moves.to_a.to_h { |pair| pair.map { "body.#{it}" } }, Shape::Move.all(gone, left.index_with { before[it] }, after)
    end
  end
end
