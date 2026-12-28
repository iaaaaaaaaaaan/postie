require "test_helper"
require "test_helpers/sns_test_helper"

class Source::SnsCertificateTest < ActiveSupport::TestCase
  include SnsTestHelper

  test "a certificate that postie has is used again" do
    assert_nil refusal
    assert_equal [ FakeAws::CERTIFICATE_URL ], asked_of_aws

    assert_nil refusal
    assert_empty asked_of_aws
  end

  test "a certificate counts only between its dates, also when postie has it already" do
    sign_until 1.hour.from_now
    assert_nil refusal

    [ 2.hours, -3.days ].each do |away|
      travel away
      assert_equal [ 401, "The certificate of the signature was not valid when the message came." ], refusal.to_h.values
    end
  end

  test "a message that came while its certificate was valid can still pass later" do
    sign_until 1.hour.from_now
    message = notification
    came_at = Time.current

    travel 2.hours

    assert_nil refusal(Webhook.new(headers: message.headers, body: message.body, received_at: came_at))
  end

  {
    "a server that nobody vouches for" => -> { FakeCertificates.certify("sns.us-west-2.amazonaws.com") },
    "a server of another name" => -> { FakeCertificates.certify("example.com", by: FakeCertificates.root) }
  }.each do |who, certificate|
    test "postie takes no certificate from #{who} at the address of Amazon SNS" do
      aws.proves_itself_with certificate.call

      assert_equal 503, refusal.status
      assert_empty asked_of_aws
    end
  end

  {
    "is not there" => [ ->(aws) { aws.pages.clear }, "and the answer was 404." ],
    "is something else" => [ ->(aws) { aws.pages[FakeAws::CERTIFICATE_URL] = "<html>" }, "and got something else." ],
    "cannot be reached" => [ ->(aws) { aws.stop }, "and got no answer." ]
  }.each do |problem, (cause, outcome)|
    test "Amazon SNS has to send a message again when the certificate #{problem}" do
      message = notification
      cause.call(aws)

      refusal = refusal(message)
      assert_equal 503, refusal.status
      assert_match(/\Apostie needs a certificate from \S+ to check the signature, #{outcome}\z/, refusal.reason)

      start_aws
      assert_nil refusal(message)
    end
  end

  test "postie waits for a certificate only so long, however slowly it comes" do
    start_aws { sleep }
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    stub_const(Source::SnsCertificate, :TIME_LIMIT, 0.2) { assert_equal 503, refusal.status }

    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2
  end

  test "the answer to a request for a certificate cannot lead somewhere else" do
    aws.redirects_to "https://example.com/a.pem"

    assert_equal 503, refusal.status
    assert_equal [ FakeAws::CERTIFICATE_URL ], asked_of_aws
  end

  private
    def sign_until(time)
      signer = FakeCertificates.certify("sns.amazonaws.com", FakeCertificates.rsa_key, till: time)
      aws.pages[FakeAws::CERTIFICATE_URL] = signer.certificate.to_pem
    end

    def refusal(message = notification)
      Source::SnsSignature.new(message).refusal
    end
end
