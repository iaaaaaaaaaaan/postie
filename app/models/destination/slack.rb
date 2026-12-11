class Destination::Slack < Destination
  WEBHOOK_URL = %r{\A#{Regexp.union([ "https://hooks.slack.com/", Rails.configuration.x.slack.fake_url ].compact)}[\w/-]+\z}

  DEFAULT_TEMPLATE = "New event from *{{ source.name }}*: <{{ event.url }}|View>"

  LIQUID = Liquid::Environment.build(error_mode: :strict)

  store_accessor :config, :webhook_url

  validates :webhook_url, format: { with: WEBHOOK_URL, message: "must start with https://hooks.slack.com/" }

  def self.model_name = Destination.model_name

  def template_error(template)
    parse(template)
    nil
  rescue Liquid::Error, SystemStackError => error
    error.message
  end

  private
    def parse(template)
      Liquid::Template.parse(template, environment: LIQUID, line_numbers: true)
    end
end
