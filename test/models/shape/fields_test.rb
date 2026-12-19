require "test_helper"

class Shape::FieldsTest < ActiveSupport::TestCase
  test "every key is a field, with a star for any item of a list" do
    fields = fields_of({ "sender" => { "login" => "octocat" }, "commits" => [ { "id" => 1 }, { "url" => "u" } ], "by_id" => { "42" => "x" }, "a.b" => 1, "" => 2 }, "x-event" => "push")

    assert_equal %w[ body body.by_id body.by_id.* body.commits body.commits.* body.commits.*.id body.commits.*.url body.sender body.sender.login headers headers.x-event ], fields.paths.sort
    assert_equal "octocat", fields["body.sender.login"]
  end

  test "nothing to tell is not a field that is missing" do
    fields = fields_of({ "merged_by" => nil, "labels" => [], "metadata" => {}, "sender" => { "id" => 1 } })

    %w[ body.merged_by.login body.labels.*.name body.metadata.order.id ].each { |path| assert_not fields.lack?(path), path }
    %w[ body.sender.login body.actor body.actor.login ].each { |path| assert fields.lack?(path), path }
  end

  test "a body that is no object has fields too" do
    assert_equal %w[ body body.* headers ], fields_of([ 1, 2 ]).paths.sort
    assert_equal %w[ body headers ], fields_of("hello").paths.sort
  end

  test "an event with more fields than postie can keep has none" do
    assert_nil fields_of((0..Shape::Fields::MOST).index_by { "key#{it}" })
  end

  private
    def fields_of(body, headers = {})
      Shape::Fields.of({ body:, headers: })
    end
end
