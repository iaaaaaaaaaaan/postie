# The message of a connection as a person saved it. The connection can have a destination of another kind by now, so a
# version knows which kind it was made for.
class Connection::Version < ApplicationRecord
  belongs_to :connection
  belongs_to :user, optional: true

  scope :newest_first, -> { order(id: :desc) }
end
