class Project < ApplicationRecord
  has_many :memberships
  has_many :users, through: :memberships
  has_many :sources
  has_many :destinations
  has_many :connections
  has_many :drafts
  has_many :change_log, class_name: "Change"

  # Whoever comes from the identity provider is in the only project. Once there are more, somebody adds them to one.
  def self.only_one
    one? ? all : none
  end

  def events
    Event.where(source: sources)
  end

  def deliveries
    Delivery.where(connection: connections)
  end
end
