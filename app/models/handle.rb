# What a person is called in one place: a login that events have, or the id that a kind of destination mentions them by.
# A value of an event finds its person by one of them, or by their address, unless it could be someone else's too
# (finder in edges.js). A handle belongs to one person only within its kind.
class Handle < ApplicationRecord
  Kind = Data.define(:label, :example, :format, :rule)
  GITHUB = Kind.new("GitHub login", "mina", /\A[a-z\d](?:-?[a-z\d]){0,38}\z/i, "is letters, digits and single dashes")

  include Recorded

  belongs_to :user
  records_changes of: :user, shows: %i[ name ], skips: %i[ kind user_id ]

  normalizes :name, with: ->(name) { name.strip }
  before_validation { self.name = name&.delete_prefix("@") unless kind == "matrix" } # only there is it part of the name

  validates :kind, inclusion: { in: ->(_) { kinds.keys } }
  validates :name, uniqueness: { scope: :kind, case_sensitive: false, message: "belongs to another person" }
  validate { errors.add(:name, definition.rule) if definition && !name.match?(definition.format) }

  class << self
    def kinds
      @kinds ||= { "github" => GITHUB, **Destination.kinds.select(&:handle).to_h { [ it.kind, it.handle ] } }
    end

    # An error names the field as the form does.
    def human_attribute_name(name, options = {})
      (options[:base]&.definition&.label if name.to_s == "name") || super
    end

    # The names of everyone, for the mentions of a transform. A person who is deactivated is never mentioned, but a name
    # that they share with someone else still says nothing about who is meant.
    def directory
      User.joins(:handles).distinct.order(:id).includes(:handles).map do |user|
        { email: user.email_address, **({ deactivated: true } if user.deactivated_at?), **user.handles.to_h { [ it.kind, it.name ] } }
      end
    end
  end

  def definition = self.class.kinds[kind]
  def position = self.class.kinds.keys.index(kind)

  def label_for(_) = definition&.label || kind
  def side_of(_, name) = name ? Change::Side.whole(name) : Change::Side::NOTHING

  # One for each kind, whichever row has it.
  def setup_values
    { kind => name }
  end
end
