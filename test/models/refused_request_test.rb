require "test_helper"

class RefusedRequestTest < ActiveSupport::TestCase
  setup { @source = sources(:github) }

  test "a kept body has the bytes that arrived" do
    body = "\xFF\x00\r\n".dup.force_encoding(Encoding::UTF_8)
    @source.receive(Webhook.new(body:))

    assert_equal body, RefusedRequest.sole.webhook.body
    assert_instance_of Webhook::Unreadable, RefusedRequest.sole.webhook.reading
  end

  test "requests expire after 7 days" do
    old, recent = [ 7.days + 1.minute, 7.days - 1.minute ].map do |age|
      travel_to(age.ago) { @source.receive(Webhook.new(body: "hello")) }
      RefusedRequest.newest_first.first
    end

    assert_equal [ recent ], RefusedRequest.kept
    RefusedRequest.expire
    assert_equal [ recent ], RefusedRequest.all
    assert_raises(ActiveRecord::RecordNotFound) { old.reload }
  end

  test "deleting a source deletes its refused requests, and no others" do
    [ @source, sources(:shop) ].each { it.receive(Webhook.new(body: "hello")) }

    @source.destroy!

    assert_equal [ sources(:shop) ], RefusedRequest.all.map(&:source)
  end

  test "a list loads no body" do
    @source.receive(Webhook.new(body: "hello"))

    assert_not RefusedRequest.without_bodies.sole.has_attribute?(:body)
  end
end
