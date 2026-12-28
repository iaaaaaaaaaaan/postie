class Project < ApplicationRecord
  has_many :memberships
  has_many :users, through: :memberships
  has_many :sources
  has_many :destinations
  has_many :connections
  has_many :lost_fields, through: :connections
  has_many :causes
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

  # The changes of people are of no project, and show while there is only one.
  def changes_to_show
    if Project.one?
      Change.where(project: self).or(Change.where(project: nil, subject_type: "User"))
    else
      change_log
    end
  end
end
