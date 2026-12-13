class ComponentsController < ApplicationController
  layout "base"
  allow_unauthenticated_access

  class SampleSource
    include ActiveModel::Model
    include ActiveModel::Attributes

    attribute :name, :string
    attribute :signing_secret, :string
    attribute :channel, :string
    attribute :notes, :string
    attribute :connection, :string
    attribute :verified, :boolean
    attribute :active, :boolean

    validates :name, :signing_secret, :channel, :notes, :connection, presence: true
    validates :verified, :active, acceptance: { accept: true, allow_nil: false, message: "must be on" }

    def self.model_name = ActiveModel::Name.new(self, nil, "Source")
  end

  def index
    @source = SampleSource.new(
      name: "GitHub", signing_secret: "whsec_sample", channel: "#deploys",
      notes: "Sends every push to the main branch.", connection: "GitHub to #deploys",
      verified: true, active: true
    )
    @invalid_source = SampleSource.new(verified: false, active: false).tap(&:validate)
  end

  def explorer
  end
end
