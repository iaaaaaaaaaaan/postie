class ApplicationRecord < ActiveRecord::Base
  PIECE = 1.megabyte
  BATCH = 100
  PAUSE = 0.01.seconds

  primary_abstract_class

  # A connection keeps its prepared statements, and each keeps the values that it got last: tens of MB after a large event.
  # A new connection starts small. One in a transaction stays.
  def self.drop_buffers
    lease_connection.then { it.disconnect! unless it.transaction_open? }
  end

  # Every webhook waits for a transaction that writes, so each deletes only a little, and leaves the others a moment.
  def self.delete_in_batches
    sleep PAUSE while limit(BATCH).delete_all.positive?
  end

  def in_pieces(column)
    Enumerator.new do |pieces|
      1.step(by: PIECE) do |start|
        piece = piece_of(column, start)
        pieces << piece
        break if piece.size < PIECE
      end
    end
  end

  private
    # The query cache would keep every piece until the end of the request.
    def piece_of(column, start)
      part = Arel::Nodes::NamedFunction.new("substr", [ self.class.arel_table[column], start, PIECE ])
      piece = self.class.uncached { self.class.where(id:).pick(part) }

      piece || raise(ActiveRecord::RecordNotFound, "The row went away before all of it was read.")
    end
end
