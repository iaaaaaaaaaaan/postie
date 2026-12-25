# The fields that a kind of destination asks for, kept in its encrypted config:
#
#   setup :webhook_url, as: :url, label: "Webhook URL", secret: true
#
# The form draws them in this order. A field with `only` belongs to one choice of another field, and is
# forgotten with that choice. An `optional` one can stay empty. The `guide` is the page where the service shows how
# to get the value. A hint has two lines at most, without its guide, and `more` is what else there is to know: the words to press, and what
# they open. A URL that is no secret itself says where the secrets go.
module Destination::Setup
  extend ActiveSupport::Concern
  include SavedSecrets

  Field = Data.define(:name, :as, :label, :hint, :more, :guide, :placeholder, :choices, :secret, :only, :optional) do
    def initialize(hint: nil, more: nil, guide: nil, placeholder: nil, choices: nil, secret: false, only: {}, optional: false, **) = super

    def for?(destination)
      only.all? { |other, choice| destination.public_send(other) == choice }
    end
  end

  included do
    class_attribute :fields, default: [], instance_writer: false

    before_validation { fields.each { |field| config.delete(field.name.to_s) unless field.for?(self) } }
  end

  class_methods do
    def setup(name, **options)
      self.fields += [ Field.new(name:, **options) ]
      store_accessor :config, name
      takes_secret name if options[:secret]
    end

    def human_attribute_name(name, ...)
      fields.find { it.name == name.to_sym }&.label || super
    end
  end

  private
    def saved_fields = config_in_database

    def used_secrets
      fields.select { it.secret && it.for?(self) }.map(&:name)
    end

    def addresses
      fields.select { it.as == :url && !it.secret }.map { [ public_send(it.name), saved_fields[it.name.to_s] ] }
    end

    # A form asks for it, but a row can come from somewhere else.
    def needed(field)
      public_send(field).presence or raise Destination::Unready, "#{name} has no #{self.class.human_attribute_name(field)}. Edit this destination and fill it in."
    end
end
