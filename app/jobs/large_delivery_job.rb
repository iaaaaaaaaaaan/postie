# A worker holds a large event several times over while it delivers it: as a tree, as JSON, and in the process of its
# transform. So postie delivers one large event at a time, across its workers, and the memory that README.md asks for
# holds one. A destination that takes its deliveries in a line transforms them in its LineJob instead, one at a time.
class LargeDeliveryJob < DeliveryJob
  limits_concurrency to: 1, key: "all"

  after_perform { ApplicationRecord.drop_buffers }
end
