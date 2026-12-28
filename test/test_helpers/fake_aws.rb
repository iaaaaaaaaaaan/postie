require "test_helpers/fake_certificates"
require "test_helpers/raw_server"

# Stands in for AWS as an HTTP proxy, so postie asks for the addresses of AWS as they are. It signs as Amazon SNS does.
class FakeAws
  TOPIC = "arn:aws:sns:us-west-2:123456789012:deploys"
  CERTIFICATE = "SimpleNotificationService-0123456789abcdef.pem"
  CERTIFICATE_URL = "https://sns.us-west-2.amazonaws.com/#{CERTIFICATE}"
  DIGESTS = { "1" => "SHA1", "2" => "SHA256" }

  attr_reader :asked, :pages

  def initialize(&before_answer)
    @asked = Queue.new
    @pages = { CERTIFICATE_URL => FakeCertificates.signer.certificate.to_pem }
    @before_answer = before_answer
    @proxy = RawServer.new { |client| serve client }
  end

  def url
    @proxy.url
  end

  def clients
    @proxy.clients
  end

  def stop
    @proxy.stop
  end

  def redirects_to(url)
    @redirect = url
  end

  # The certificate with which the stand-in proves to be the host that postie asks.
  def proves_itself_with(pair)
    @server = pair
  end

  # What Amazon SNS sends. The fields that nil stands for are not there.
  def body(type, by: FakeCertificates.signer, **changed)
    fields = fields_of(type).merge(changed.transform_keys(&:to_s))
    text = signed_fields(type).filter_map { |name| "#{name}\n#{fields[name]}\n" if fields[name] }.join
    signature = by.key.sign(DIGESTS.fetch(fields["SignatureVersion"], "SHA256"), text)

    JSON.pretty_generate fields.merge("Signature" => [ signature ].pack("m0")).compact
  end

  def headers(type, message_id: "22b80b92-fdea-4c2c-8f9d-bdfb0c7bf324")
    {
      "content-type" => "text/plain; charset=UTF-8",
      "user-agent" => "Amazon Simple Notification Service Agent",
      "x-amz-sns-message-type" => type,
      "x-amz-sns-message-id" => message_id,
      "x-amz-sns-topic-arn" => TOPIC
    }
  end

  private
    def fields_of(type)
      fields = {
        "Type" => type,
        "MessageId" => "22b80b92-fdea-4c2c-8f9d-bdfb0c7bf324",
        "TopicArn" => TOPIC,
        "Subject" => nil,
        "Message" => "Hello world!",
        "Timestamp" => Time.current.utc.iso8601(3),
        "SignatureVersion" => "1",
        "Signature" => nil,
        "SigningCertURL" => CERTIFICATE_URL
      }
      if type == "Notification"
        fields.merge("UnsubscribeURL" => "https://sns.us-west-2.amazonaws.com/?Action=Unsubscribe")
      else
        fields.merge("Token" => "2336412f", "SubscribeURL" => "https://sns.us-west-2.amazonaws.com/?Action=Confirm")
      end
    end

    # https://docs.aws.amazon.com/sns/latest/dg/sns-verify-signature-of-message-verify-message-signature.html
    def signed_fields(type)
      if type == "Notification"
        %w[ Message MessageId Subject Timestamp TopicArn Type ]
      else
        %w[ Message MessageId SubscribeURL Timestamp Token TopicArn Type ]
      end
    end

    def serve(client)
      _, target = client.gets("\r\n\r\n").split(" ", 3)
      host = target.delete_suffix(":443")
      client.write "HTTP/1.1 200 OK\r\n\r\n"
      client = with_tls(client, host)
      _, path = client.gets("\r\n\r\n").split(" ", 3)

      answer client, "https://#{host}#{path}"
    rescue OpenSSL::SSL::SSLError
      nil # postie did not trust the server, and left.
    end

    def with_tls(client, host)
      server = @server || FakeCertificates.certify(host, by: FakeCertificates.root)
      context = OpenSSL::SSL::SSLContext.new
      context.add_certificate(server.certificate, server.key)

      OpenSSL::SSL::SSLSocket.new(client, context).tap do |socket|
        socket.sync_close = true
        socket.accept
      end
    end

    def answer(client, url)
      @asked << url
      @before_answer&.call
      page = @pages[url].to_s
      client.write "HTTP/1.1 #{status_for(page)}\r\nContent-Length: #{page.bytesize}\r\nConnection: close\r\n\r\n", page
      client.close
    end

    def status_for(page)
      if @redirect
        "302 Found\r\nLocation: #{@redirect}"
      elsif page.empty?
        "404 Not Found"
      else
        "200 OK"
      end
    end
end
