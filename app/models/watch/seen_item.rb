# An item that postie found at a watched URL, and never makes an event of again. The key stands for the id of the item, which
# can be longer than an index allows.
class Watch::SeenItem < ApplicationRecord
  KEPT = 5_000

  belongs_to :watch
end
