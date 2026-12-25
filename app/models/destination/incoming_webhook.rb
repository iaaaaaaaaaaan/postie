# A chat that hands out a URL to post to. Whoever has the URL can post there, so all of it is a secret.
module Destination::IncomingWebhook
  extend ActiveSupport::Concern
  include Destination::OverHttp

  # Development and test also take a stand-in on this machine.
  STAND_IN = Rails.configuration.x.destinations.stand_in

  class_methods do
    def ids? = false

    def takes_webhook_url(format, hint:, message:, guide: nil, placeholder: nil)
      setup(:webhook_url, as: :url, label: "Webhook URL", secret: true, guide:, placeholder:, hint: "#{hint} Anyone who has the URL can post to it.")
      validates :webhook_url, format: { with: /\A(?:#{Regexp.union([ format, STAND_IN ].compact)})\z/, message: }
      validates :webhook_url, web_url: true, unless: -> { errors.include?(:webhook_url) }
    end
  end

  private
    def request_for(message)
      Destination::OverHttp::Request.new("POST", uri_for(message), { "content-type" => "application/json", "user-agent" => "postie/1.0" }, body_for(message).to_json)
    end

    def uri_for(message) = uri_of(webhook_url)
    def body_for(message) = message.payload

    def uri_with(**parameters)
      uri_of(webhook_url).tap { |uri| uri.query = [ uri.query, parameters.to_query ].compact_blank.join("&") }
    end

    def secrets
      uri = uri_of(webhook_url)
      [ uri.path, *URI.decode_www_form(uri.query.to_s).map(&:last) ]
    end
end
