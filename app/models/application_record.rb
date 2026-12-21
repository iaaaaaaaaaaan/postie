class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  # libpq keeps a buffer as large as the largest value that a connection sent or read, for as long as the connection lives:
  # tens of MB in each connection after a large event. A new connection starts small. One in a transaction stays.
  def self.drop_buffers
    lease_connection.then { it.disconnect! unless it.transaction_open? }
  end
end
