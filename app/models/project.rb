class Project < ApplicationRecord
  include Nameable, Recorded

  # postie is not made for a time without one.
  before_destroy -> { throw :abort unless Project.many? }

  # First, so that nothing goes while one of them is there.
  has_many :sources, dependent: :restrict_with_error
  has_many :destinations, dependent: :restrict_with_error
  has_many :connections
  has_many :lost_fields, through: :connections
  has_many :causes, dependent: :delete_all
  has_many :drafts, dependent: :delete_all
  has_many :change_log, class_name: "Change", dependent: :delete_all
  has_many :memberships, dependent: :delete_all
  has_many :users, through: :memberships

  # Those who can sign in.
  has_many :admins, -> { active.where(memberships: { admin: true }) }, through: :memberships, source: :user

  records_changes shows: %i[ name ]

  # Two names that look the same on a page are the same.
  normalizes :name, with: ->(name) { name.squish }
  validates :name, uniqueness: { case_sensitive: false }

  after_destroy -> { Change.record(self, "updated", { "deletes_at" => [ nil, Time.current ] }) }

  # Whoever comes from the identity provider is in the only project. Once there are more, somebody adds them to one.
  def self.only_one
    one? ? all : none
  end

  # Tells each admin by mail. False when nobody can hear of it.
  def alert(title:, **news)
    title = "#{name}: #{title}" if Project.many?
    readers = ActionMailer::Base.perform_deliveries ? memberships.where(user: admins) : Membership.none

    readers.each { |membership| Alert.create!(membership:, title:, **news) }
    readers.any?
  end

  def empty?
    sources.none? && destinations.none?
  end

  def deletable?
    empty? && Project.many?
  end

  def events
    Event.where(source: sources)
  end

  def deliveries
    Delivery.where(connection: connections)
  end
end
