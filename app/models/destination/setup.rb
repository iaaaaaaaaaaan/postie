# The fields that a kind of destination asks for, kept in its encrypted config:
#
#   setup :webhook_url, as: :url, label: "Webhook URL", secret: true
#
# The form draws them in this order. A field with `only` belongs to one choice of another field, and is
# forgotten with that choice. An `optional` one can stay empty. The `guide` is the page where the service shows how
# to get the value. A hint has two lines at most, without its guide.
#
# A saved secret is never shown, so an empty field keeps it. A URL that is no secret itself says where the secrets go,
# and only the place that they were pasted for gets them.
module Destination::Setup
  extend ActiveSupport::Concern

  GIVEN_TO_NO_OTHER_PLACE = "must be pasted again, because postie gives the saved one to no other place"

  Field = Data.define(:name, :as, :label, :hint, :guide, :placeholder, :choices, :secret, :only, :optional) do
    def initialize(hint: nil, guide: nil, placeholder: nil, choices: nil, secret: false, only: {}, optional: false, **)
      super
    end

    def for?(destination)
      only.all? { |other, choice| destination.public_send(other) == choice }
    end
  end

  included do
    class_attribute :fields, default: [], instance_writer: false

    before_validation { fields.each { |field| config.delete(field.name.to_s) unless field.for?(self) } }
    validate :secrets_stay_in_their_place, on: :update
    after_save { pasted.clear }
  end

  class_methods do
    def setup(name, **options)
      self.fields += [ Field.new(name:, **options) ]
      store_accessor :config, name
      keep_when_left_empty name if options[:secret]
    end

    def keep_when_left_empty(name)
      define_method("#{name}=") do |value|
        if value.present?
          pasted << name
          super(value.strip)
        end
      end
    end

    # The change log asks Destination itself about one that is gone.
    def human_attribute_name(name, ...)
      known = fields.presence || kinds.flat_map(&:fields)
      known.find { |field| field.name == name.to_sym }&.label || super
    end
  end

  # Whether the next save has the saved secret when nobody pastes another one.
  def keeps?(secret)
    saved?(secret) && !pasted?(secret) && !moved?
  end

  # Whether a person pasted one that is not saved yet. The form cannot show it, so they have to paste it again.
  def pasted?(secret)
    pasted.include?(secret)
  end

  private
    def pasted
      @pasted ||= Set.new
    end

    def saved?(secret)
      config_in_database[secret.to_s].present?
    end

    # Or a person could send the saved secrets to a place of their own, and read them there.
    def secrets_stay_in_their_place
      if moved?
        kept = fields.select { |field| field.secret && field.for?(self) && saved?(field.name) && !pasted?(field.name) }
        kept.each { |field| errors.add(field.name, GIVEN_TO_NO_OTHER_PLACE) }
      end
    end

    # A URL that no request can go to is no place, and is refused as such.
    def moved?
      open_urls = fields.select { |field| field.as == :url && !field.secret }

      open_urls.any? do |field|
        place = place_of(public_send(field.name))
        place && place != place_of(config_in_database[field.name.to_s])
      end
    end

    # A scheme, a host and a port, or nil when no request can go there.
    def place_of(url)
      uri = URI(url.to_s)
      [ uri.scheme, uri.hostname.downcase, uri.port ] if uri.is_a?(URI::HTTP) && uri.hostname.present?
    rescue URI::Error
      nil
    end
end
