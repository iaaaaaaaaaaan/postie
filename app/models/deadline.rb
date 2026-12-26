# How long postie waits for someone else, for everything together. A timeout of Net::HTTP or Net::SMTP is for one wait and
# starts again with each byte, so an answer that comes a byte at a time never meets it.
module Deadline
  LIMIT = 30.seconds

  # What the block asks of others has this limit instead.
  def self.within(limit, &) = Current.set(time_limit: limit, &)

  # Ends the block with a Timeout::Error when its time is over, wherever it is. So the block works with a socket alone, and
  # never with the database.
  def self.enforce(&)
    limit = Current.time_limit || LIMIT

    # Net::HTTP can wait for the rest of a chunk before it lets go, and the second timeout ends that wait.
    Timeout.timeout(limit + 1) { Timeout.timeout(limit, &) }
  end
end
