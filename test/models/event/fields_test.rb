require "test_helper"

class Event::FieldsTest < ActiveSupport::TestCase
  test "a person can pick each field of a large event, such as a pull request with more than 500" do
    fields = fields_of(pull_request: (1..526).to_h { |number| [ "field_#{number}", {} ] }, sender: { login: "octocat" })

    assert_includes fields.all.map(&:path), "body.sender.login"
  end

  test "a flow cannot read a key with a dot or without a name, nor what is under it, so nobody is offered one" do
    paths = fields_of("a.b" => { c: 1 }, "" => { d: 1 }, e: { f: 1 }).all.map(&:path)

    assert_equal %w[ body.e body.e.f ], paths.select { |path| path.start_with?("body") }
  end

  test "a list gives the fields of its first item, or the item itself" do
    fields = fields_of(commits: [ { id: "a", author: { name: "Ana" } }, { url: "b" } ], tags: %w[ new ])

    assert_equal [ "id", "author", "author.name" ], fields.of_items("body.commits").map(&:path)
    assert_equal [ [ "", "new" ] ], fields.of_items("body.tags").map { |field| [ field.path, field.value ] }
    assert_empty fields.of_items("body.missing")
  end

  private
    def fields_of(body)
      Event::Fields.new(sources(:shop).events.create!(headers: {}, body: body.to_json))
    end
end
