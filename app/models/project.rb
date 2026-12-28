class Project < ApplicationRecord
  has_many :memberships
  has_many :users, through: :memberships
  has_many :drafts

  # Whoever comes from the identity provider is in the only project. Once there are more, somebody adds them to one.
  def self.only_one
    one? ? all : none
  end
end
