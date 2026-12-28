# A chat that hands out a URL to post to. Whoever has the URL can post there, so all of it is a secret.
module Destination::IncomingWebhook
  extend ActiveSupport::Concern

  # Development and test also take a stand-in on this machine.
  STAND_IN = Rails.configuration.x.destinations.stand_in

  class_methods do
    def ids?
      false
    end

    def takes_webhook_url(format, hint:, message:, guide:, placeholder: nil)
      hint = "#{hint} Anyone who has the URL can post to it."
      setup(:webhook_url, as: :url, label: "Webhook URL", secret: true, guide:, placeholder:, hint:)

      formats = Regexp.union([ format, STAND_IN ].compact)
      validates :webhook_url, format: { with: /\A(?:#{formats})\z/, message: }
    end
  end

  private
    def request_for(message)
      headers = { "content-type" => "application/json", "user-agent" => "postie/1.0" }
      Destination::OverHttp::Request.new(uri, headers, message.payload.to_json)
    end

    def uri
      uri_of(webhook_url)
    end

    def secrets
      uri = uri_of(webhook_url)
      [ uri.path, *URI.decode_www_form(uri.query.to_s).map(&:last) ]
    end
end
