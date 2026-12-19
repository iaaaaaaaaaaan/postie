require "test_helper"

class Shape::MoveTest < ActiveSupport::TestCase
  # A lost field with its last value, the body without it, and where its value went.
  {
    "a name that changed" => [ "body.sender.login", "octocat", { actor: { login: "hubot", id: 7 } }, "body.actor.login" ],
    "the last name that changed" => [ "body.user.login", "octocat", { user: { username: "hubot", id: 7 } }, "body.user.username" ],
    "a longer way to the same name" => [ "body.invoice.subscription", "sub_1", { invoice: { parent: { subscription_details: { subscription: "sub_2" } } } }, "body.invoice.parent.subscription_details.subscription" ],
    "a name in each item" => [ "body.commits.*.author.name", "Ana", { commits: [ { committer: { name: "Ben" } } ] }, "body.commits.*.committer.name" ],
    "into a list" => [ "body.object.ends", 5, { object: { items: [ { ends: 6 } ] } }, "body.object.items.*.ends" ],
    "two names that fit, and one with the old value" => [ "body.sender.login", "octocat", { actor: { login: "octocat" }, owner: { login: "hubot" } }, "body.actor.login" ],
    "two names that fit as well" => [ "body.sender.login", "octocat", { actor: { login: "hubot" }, owner: { login: "monalisa" } }, nil ],
    "a value of another type" => [ "body.total", 12, { amount: "12 USD" }, nil ],
    "nothing new" => [ "body.sender.login", "octocat", {}, nil ],
    "out of each item" => [ "body.commits.*.name", "Ana", { name: "Ben" }, nil ]
  }.each do |name, (path, value, body, to)|
    test "#{name} gives #{to || "nothing to offer"}" do
      fields = Shape::Fields.of({ body: body.as_json })
      found = Shape::Move.of(path, value, fields, fields.paths - [ "body" ])

      to ? assert_equal(to, found) : assert_nil(found)
    end
  end
end
