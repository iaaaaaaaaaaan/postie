require "test_helper"
require "test_helpers/endpoint_test_helper"

class Destination::SetupTest < ActiveSupport::TestCase
  include EndpointTestHelper

  TO_NO_OTHER_PLACE = "must be pasted again, because postie gives the saved one to no other place"

  {
    "an endpoint with a token" => [ Destination::Http, :url, { sign_in: "bearer", token: "a-secret" } ],
    "an endpoint with a password" => [ Destination::Http, :url, { sign_in: "basic", user: "postie", password: "a-secret" } ],
    "an endpoint with a header" => [ Destination::Http, :url, { sign_in: "header", header_name: "x-api-key", header_value: "a-secret" } ],
    "a Matrix room" => [ Destination::Matrix, :homeserver, { room_id: "!abc:example.org", access_token: "a-secret" } ],
    "a bucket of a store" => [ Destination::S3, :bucket_url, { access_key_id: "postie", secret_access_key: "a-secret" } ]
  }.each do |name, (kind, address, config)|
    test "what is secret of #{name} stays in the place that it was pasted for" do
      secrets = kind.fields.select { it.secret && config.key?(it.name) }
      empty = secrets.to_h { [ it.name, "" ] }
      id = kind.create!(name: "team", address => "https://api.example.com/v1", **config).id

      %w[ https://other.example.com/v1 https://example.com/v1 http://api.example.com/v1 https://api.example.com:8443/v1 ].each do |url|
        destination = Destination.find(id)

        assert_not destination.update(address => url, **empty), url
        assert_equal secrets.map { "#{it.label} #{TO_NO_OTHER_PLACE}" }, destination.errors.full_messages
        assert_equal "https://api.example.com/v1", Destination.find(id).public_send(address)
      end

      %w[ https://api.example.com/v2 https://API.example.com/v2 https://api.example.com:443/v2 ].each do |url|
        assert Destination.find(id).update(address => url, **empty), url
        assert_equal config, Destination.find(id).then { |saved| config.to_h { |field, _| [ field, saved.public_send(field) ] } }
      end

      assert Destination.find(id).update(address => "https://other.example.com/v1", **config), "pasted again"
      assert_equal "https://other.example.com/v1", Destination.find(id).public_send(address)
    end
  end

  {
    Destination::Slack => [ { webhook_url: "http://127.0.0.1:9/a" }, { webhook_url: "http://127.0.0.1:9/b" } ],
    Destination::Telegram => [ { bot_token: "1:#{"a" * 35}", chat_id: "-1" }, { bot_token: "1:#{"b" * 35}", chat_id: "-1" }, { bot_token: "1:#{"a" * 35}", chat_id: "-2" } ],
    Destination::Http => [ { url: "https://api.example.com/v1", most_per_second: "" }, { url: "https://api.example.com/v1", most_per_second: "5" }, { url: "https://api.example.com/v1", sign_in: "bearer", token: "a-secret" } ]
  }.each do |kind, setups|
    test "a destination of #{kind.title} is made once, and one with another name or another field is another one" do
      ways = [ *setups.map { { name: "billing", **it } }, { name: "team", **setups.first } ]
      made = ways.map { kind.new(it).save_once }

      assert_equal ways.size, made.uniq.size
      assert_equal made, ways.map { kind.new(it).save_once }
      made.first.delete_later
      assert_not_equal made.first, kind.new(ways.first).save_once
    end
  end

  # AWS shows the secret of a key once, so a person could only make a new key.
  test "the secret of an access key stays for every bucket and queue of Amazon, and for no other host" do
    key = { access_key_id: "AKIAIOSFODNN7EXAMPLE", secret_access_key: "a-secret" }
    queue = Destination::Sqs.create!(name: "team", queue_url: "https://sqs.us-east-1.amazonaws.com/123456789012/orders", **key)
    assert queue.update(queue_url: "https://sqs.eu-west-1.amazonaws.com/123456789012/orders")

    bucket = Destination::S3.create!(name: "team", bucket_url: "https://acme.s3.us-east-1.amazonaws.com", **key)
    %w[ https://acme-events.s3.us-east-1.amazonaws.com https://s3.eu-west-1.amazonaws.com/acme https://s3-us-gov-west-1.amazonaws.com/acme https://acme.s3.dualstack.us-west-2.amazonaws.com https://acme.s3.amazonaws.com ].each do |url|
      assert bucket.update(bucket_url: url), url
    end
    %w[
      http://acme.s3.us-east-1.amazonaws.com https://acme.s3.us-east-1.amazonaws.com:8443 https://acme.s3.cn-north-1.amazonaws.com.cn https://s3.us-east-1.amazonaws.com.example.com/acme
      https://ec2-203-0-113-7.compute-1.amazonaws.com/acme https://s3-acme-7.us-east-1.elb.amazonaws.com/acme https://storage.example.com/s3.amazonaws.com
    ].each do |url|
      assert_not bucket.update(bucket_url: url), url
      assert_equal [ "Secret access key #{TO_NO_OTHER_PLACE}" ], bucket.errors.full_messages
      bucket.reload
    end
  end

  test "a secret that was pasted once counts for that change alone" do
    destination = forward(url: "https://api.example.com/", sign_in: "bearer", token: "a-secret")

    assert destination.update(url: "https://other.example.com/", token: "another")
    assert_not destination.update(url: "https://api.example.com/")
  end

  test "an address without a secret can change, and a secret does not come back with the old sign-in" do
    destination = forward(url: "https://api.example.com/", sign_in: "bearer", token: "a-secret")

    assert destination.update(url: "https://other.example.com/", sign_in: "none")
    assert_not destination.update(url: "https://api.example.com/", sign_in: "bearer")
    assert_equal [ "Token can't be blank" ], destination.errors.full_messages
  end

  test "a URL that is none is the only thing wrong, since nothing goes there" do
    destination = forward(url: "https://api.example.com/", sign_in: "bearer", token: "a-secret")

    assert_not destination.update(url: "htps://api.example.com/")
    assert_equal [ "Endpoint URL must be an https:// or http:// URL with a host" ], destination.errors.full_messages
  end

  # As a row can be that no form has seen.
  test "a secret that was saved without an address goes nowhere until it is pasted again" do
    destination = forward(url: "https://api.example.com/", sign_in: "bearer", token: "a-secret")
    destination.assign_attributes(url: "mailto:ops@example.com")
    destination.save!(validate: false)

    assert_not Destination.find(destination.id).update(url: "https://api.example.com/")
  end

  # It signs and is never sent, and whoever runs the endpoint copied it from postie.
  test "the signing secret of an endpoint goes along to another place" do
    destination = forward(url: "https://api.example.com/")

    assert_no_changes -> { Destination.find(destination.id).signing_secret } do
      assert destination.update(url: "https://other.example.com/")
    end
  end
end
