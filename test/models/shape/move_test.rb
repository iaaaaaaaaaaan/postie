require "test_helper"

class Shape::MoveTest < ActiveSupport::TestCase
  LOGINS = %w[ ana ben chloe dana emil fay ]
  PEOPLE = LOGINS.each_with_index.map { |login, n| { login:, id: 70 + n, email: "#{login}@example.com" } }
  BOT = { login: "support-bot", id: 1, email: "bot@example.com" }

  # How a body was, how it is now, and where each field went. Each gets the number of the event.
  {
    "an object with another name" => [ ->(n) { { sender: PEOPLE[n] } }, ->(n) { { actor: PEOPLE[n] } }, { "sender" => "actor", "sender.login" => "actor.login", "sender.id" => "actor.id", "sender.email" => "actor.email" } ],
    "another name for the same values" => [ ->(n) { { by: LOGINS[n] } }, ->(n) { { author: LOGINS[n] } }, { "by" => "author" } ],
    "the same name in other letters" => [ ->(n) { { user: { firstName: LOGINS[n] } } }, ->(n) { { user: { first_name: LOGINS[n] } } }, { "user.firstName" => "user.first_name" } ],
    "a longer way to the same name" => [
      ->(n) { { invoice: { id: n, subscription: "sub_#{n}" } } }, ->(n) { { invoice: { id: n, parent: { subscription: "sub_#{n + 50}" } } } }, { "invoice.subscription" => "invoice.parent.subscription" }
    ],
    "everything in an object of its own" => [
      ->(n) { { customer: PEOPLE[n], note: "Note #{n}", total: 900 + n } }, ->(n) { { data: { customer: PEOPLE[n], note: "Note #{n + 20}", total: 930 + n } } },
      { "customer" => "data.customer", "customer.login" => "data.customer.login", "customer.id" => "data.customer.id", "customer.email" => "data.customer.email", "note" => "data.note", "total" => "data.total" }
    ],
    "an object with another name in each item" => [
      ->(n) { { commits: [ { author: PEOPLE[n].slice(:login, :email) } ] } }, ->(n) { { commits: [ { committer: PEOPLE[n].slice(:login, :email) } ] } },
      { "commits.*.author" => "commits.*.committer", "commits.*.author.login" => "commits.*.committer.login", "commits.*.author.email" => "commits.*.committer.email" }
    ],
    "a list with another name" => [ ->(n) { { tags: [ { name: LOGINS[n], color: "red" } ] } }, ->(n) { { labels: [ { name: LOGINS[n], color: "red" } ] } }, { "tags" => "labels", "tags.*.name" => "labels.*.name", "tags.*.color" => "labels.*.color" } ],

    "one of two people" => [ ->(n) { { customer: PEOPLE[n] } }, ->(n) { { buyer: PEOPLE[n], agent: BOT } }, {} ],
    "another person" => [ ->(n) { { customer: PEOPLE[n] } }, ->(_) { { agent: BOT } }, {} ],
    "a list of people" => [ ->(n) { { customer: PEOPLE[n] } }, ->(n) { { participants: [ PEOPLE[n], BOT ] } }, {} ],
    "one item of a list" => [ ->(n) { { object: { ends_at: 5 + n } } }, ->(n) { { object: { items: [ { ends_at: 5 + n } ] } } }, {} ],
    "out of each item" => [ ->(n) { { commits: [ { sha: "abc#{n}" } ] } }, ->(n) { { commits: [ {} ], sha: "abc#{n}" } }, {} ],
    "one of two names that came, and not the one that always has the same" => [ ->(n) { { branch: "feature-#{n}" } }, ->(n) { { head: "feature-#{n + 10}", base: "main" } }, {} ],
    "one of two states" => [ ->(n) { { state: %w[ open closed ][n % 2] } }, ->(n) { { status: %w[ open closed ][n % 2], earlier_state: "closed" } }, {} ],
    "the value that it had before" => [ ->(n) { { state: %w[ open closed ][n % 2] } }, ->(n) { { previous_state: %w[ open closed ][n % 2] } }, {} ],
    "the object that it was before" => [ ->(n) { { owner: PEOPLE[n] } }, ->(n) { { changes: { old: { owner: PEOPLE[n] } } } }, {} ],
    "an amount in cents" => [ ->(n) { { amount: 2900 + n } }, ->(n) { { amount_cents: 100 * (2900 + n) } }, {} ],
    "a currency, and not the amount that is in cents now," => [
      ->(n) { { order: { amount: 2900 + n, currency: "EUR" } } }, ->(n) { { totals: { amount: 100 * (2900 + n), currency: "EUR" } } }, { "order.currency" => "totals.currency" }
    ],
    "two fields that became one" => [ ->(n) { { first_name: LOGINS[n], last_name: "Torres" } }, ->(n) { { name: "#{LOGINS[n]} Torres" } }, {} ],
    "two fields with the values of one" => [ ->(n) { { owner: LOGINS[n], author: LOGINS[n] } }, ->(n) { { user: LOGINS[n] } }, {} ],
    "a field that came by chance" => [ ->(n) { { title: "Fix #{n}" } }, ->(_) { { locale: "en-US" } }, {} ],
    "another object with a common name" => [ ->(n) { { user: { name: LOGINS[n], email: "x" } } }, ->(n) { { team: { name: LOGINS[n], slug: "platform" } } }, {} ],
    "a small value that many fields have" => [ ->(_) { { draft: true, count: 1 } }, ->(_) { { locked: true, size: 1 } }, {} ],
    "a value of another type" => [ ->(n) { { ends_at: 12 + n } }, ->(n) { { period: { ends_at: "12 May" } } }, {} ],
    "nothing new" => [ ->(n) { { sender: PEOPLE[n] } }, ->(_) { {} }, {} ]
  }.each do |name, (before, after, moves)|
    test "#{name} is #{moves.any? ? "where the fields went" : "no place to offer"}" do
      was, is = [ before, after ].map { |body| Array.new(6) { |n| Shape::Fields.of({ body: body.call(n).as_json }) } }
      left, arrived = [ was, is ].map { |events| events.flat_map(&:paths).uniq.reject { it.end_with?("*") } }.then { |old, new| [ old - new, new - old ] }
      gone = left.index_with { Shape::Gone.new(field: nil, arrived:) }

      assert_equal moves.to_h { |from, to| [ "body.#{from}", "body.#{to}" ] }, Shape::Move.all(gone, was + is)
    end
  end
end
