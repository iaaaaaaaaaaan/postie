# A record that a person names. The page after a redirect can say two names, and that has to fit in a cookie.
module Nameable
  extend ActiveSupport::Concern

  LONGEST_NAME = 150 # characters

  included do
    scope :by_name, -> { order("#{table_name}.name COLLATE NOCASE") }

    validates :name, presence: true
    validates :name, length: { maximum: LONGEST_NAME }, if: :name_changed? # A longer one from before must not stop a save.
  end
end
