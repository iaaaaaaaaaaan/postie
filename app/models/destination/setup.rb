# The fields that a kind of destination asks for, kept in its encrypted config:
#
#   setup :webhook_url, as: :url, label: "Webhook URL", secret: true
#
# The form draws them in this order. A secret is written and never shown, so an empty one keeps what is
# saved. A field with `only` belongs to one choice of another field, and is forgotten with that choice. An
# `optional` one can stay empty.
#
# A URL that is no secret itself says where the secrets go, and only the place that they were pasted for gets them.
module Destination::Setup
  extend ActiveSupport::Concern

  Field = Data.define(:name, :as, :label, :hint, :placeholder, :choices, :secret, :only, :optional) do
    def initialize(hint: nil, placeholder: nil, choices: nil, secret: false, only: {}, optional: false, **) = super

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
      return unless options[:secret]

      define_method("#{name}=") do |value|
        next if value.blank?

        pasted << name
        super(value)
      end
    end

    def human_attribute_name(name, ...)
      fields.find { it.name == name.to_sym }&.label || super
    end
  end

  def saved?(field)
    config_in_database[field.name.to_s].present?
  end

  # Whether a saved secret stays when nobody pastes it again.
  def keeps?(field)
    saved?(field) && !moved?
  end

  private
    def pasted
      @pasted ||= Set.new
    end

    # Or a person could send the saved secrets to a place of their own, and read them there.
    def secrets_stay_in_their_place
      return unless moved?

      fields.select { it.secret && it.for?(self) && saved?(it) && pasted.exclude?(it.name) }.each do |field|
        errors.add(field.name, "must be pasted again, because postie gives the saved one to no other place")
      end
    end

    # A URL that no request can go to is no place, and is refused as such.
    def moved?
      fields.select { it.as == :url && !it.secret }.any? do |field|
        place = place_of(public_send(field.name))
        place && place != place_of(config_in_database[field.name.to_s])
      end
    end

    # A scheme, a host and a port.
    def place_of(url)
      uri = URI(url.to_s)
      [ uri.scheme, uri.hostname.downcase, uri.port ] if uri.is_a?(URI::HTTP) && uri.hostname.present?
    rescue URI::Error
      nil
    end

    # A form asks for it, but a row can come from somewhere else.
    def needed(field)
      public_send(field).presence or raise Destination::Unsendable, "#{name} has no #{self.class.human_attribute_name(field)}. Edit this destination and fill it in."
    end
end
