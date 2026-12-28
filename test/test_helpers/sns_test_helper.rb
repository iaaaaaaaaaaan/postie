require "test_helpers/fake_aws"

# From the first message of Amazon SNS on, postie reaches AWS through a proxy that stands in for it.
module SnsTestHelper
  extend ActiveSupport::Concern

  included do
    teardown { stop_aws }
  end

  private
    def aws
      @aws || start_aws
    end

    def start_aws(&before_answer)
      stop_aws
      OpenSSL::SSL::SSLContext::DEFAULT_CERT_STORE.add_cert FakeCertificates.root.certificate
      @aws = FakeAws.new(&before_answer)
      ENV["http_proxy"] = @aws.url
      answer_for_dns
      @aws
    end

    # Ruby looks a host up before it takes the proxy, and a test cannot wait for a real DNS.
    def answer_for_dns
      @look_up = look_up = IPSocket.method(:getaddress)
      IPSocket.define_singleton_method(:getaddress) do |host|
        host.match?(/\Asns\..+\.amazonaws\.com/) ? "192.0.2.1" : look_up.call(host)
      end
    end

    def stop_aws
      if @aws
        ENV.delete("http_proxy")
        IPSocket.define_singleton_method(:getaddress, @look_up)
        @aws.stop
        @aws = nil
      end
    end

    def notification(**changed)
      sns_webhook("Notification", **changed)
    end

    def confirmation(**changed)
      sns_webhook("SubscriptionConfirmation", **changed)
    end

    def sns_webhook(type, **changed)
      Webhook.new(headers: aws.headers(type), body: aws.body(type, **changed))
    end

    def asked_of_aws
      Array.new(aws.asked.size) { aws.asked.pop }
    end
end
