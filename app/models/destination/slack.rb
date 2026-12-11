require "net/http"

class Destination::Slack < Destination
  WEBHOOK_URL = %r{\A#{Regexp.union([ "https://hooks.slack.com/", Rails.configuration.x.slack.fake_url ].compact)}[\w/-]+\z}
  TIMEOUTS = { open_timeout: 5, read_timeout: 10, write_timeout: 10 }

  DEFAULT_TEMPLATE = "New event from *{{ source.name }}*: <{{ event.url }}|View>"
  ESCAPES = { "&" => "&amp;", "<" => "&lt;", ">" => "&gt;" }

  module FiltersThatUndoEscaping
    %i[ url_decode base64_decode base64_url_safe_decode ].each do |name|
      define_method(name) { |*| raise Liquid::UndefinedFilter, "undefined filter #{name}" }
    end
  end

  LIMITS = { render_score_limit: 100_000, render_length_limit: 1.megabyte }

  LIQUID = Liquid::Environment.build(error_mode: :strict) do |environment|
    environment.register_filter(FiltersThatUndoEscaping)
    environment.default_resource_limits = LIMITS
  end

  store_accessor :config, :webhook_url

  validates :webhook_url, format: { with: WEBHOOK_URL, message: "must start with https://hooks.slack.com/" }

  def self.model_name = Destination.model_name

  def template_error(template)
    parse(template)
    nil
  rescue Liquid::Error => error
    error.message
  end

  def deliver(event, template)
    text = render(event, template)

    text.blank? ? Skipped.new : post(text)
  rescue Liquid::Error => error
    reject error.message
  end

  private
    def parse(template)
      Liquid::Template.parse(template, environment: LIQUID, line_numbers: true)
    end

    def render(event, template)
      variables = escape(
        "payload" => event.payload,
        "headers" => event.headers,
        "source" => { "name" => event.source.name },
        "event" => { "url" => event.url }
      )

      parse(template).render!(variables, strict_filters: true)
    end

    def escape(value)
      case value
      when String then value.gsub(/[&<>]/, ESCAPES)
      when Array then value.map { |item| escape(item) }
      when Hash then value.to_h { |key, item| [ escape(key), escape(item) ] }
      else value
      end
    end

    def post(text)
      uri = URI(webhook_url)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", **TIMEOUTS) do |http|
        http.post(uri.path, { text: }.to_json, "content-type" => "application/json")
      end

      response.is_a?(Net::HTTPOK) ? Delivered.new : reject("Slack answered #{response.code} #{response.body}")
    rescue Timeout::Error
      reject "Slack did not answer in time."
    rescue => error
      reject "The request to Slack failed. #{error.message}"
    end

    # PostgreSQL stores only UTF-8 without null characters.
    def reject(reason)
      reason = reason.dup.force_encoding(Encoding::UTF_8).scrub.delete("\0").gsub(URI(webhook_url).path, "[FILTERED]")

      Rejected.new(reason.squish.truncate(300))
    end
end
