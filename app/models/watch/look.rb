# One check of a watched URL: what the other side answered, and what postie made of it. A note has no text of the answer.
class Watch::Look < ApplicationRecord
  KEPT = 20

  belongs_to :watch

  scope :newest_first, -> { order(id: :desc) }
end
