# A worker holds a large event several times over while it delivers it: as JSON, in the process of its transform, and as
# what the transform sends. So postie delivers one large event at a time, across its workers, and the memory that README.md
# asks for holds one. A destination that takes its deliveries in a line delivers them in its LineJob instead, and waits there
# for the turn of a large one, see Delivery#take_large_turn.
class LargeDeliveryJob < DeliveryJob
  limits_concurrency to: 1, key: "all"

  after_perform { ApplicationRecord.drop_buffers }
end
