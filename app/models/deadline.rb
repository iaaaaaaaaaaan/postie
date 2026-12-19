# How long postie waits for someone else, for everything together. A timeout of Net::HTTP or Net::SMTP is for one wait and
# starts again with each byte, so an answer that comes a byte at a time never meets it.
module Deadline
  LIMIT = 30.seconds

  Over = Class.new(Timeout::Error)

  # All that the block asks of others shares one deadline, however many requests that takes.
  def self.within(limit = LIMIT, &)
    Current.set(deadline: now + limit, &)
  end

  # Ends the block with a Timeout::Error when its time is over, wherever it is. So the block works with a socket alone, and
  # never with the database. When no time is left for it, it does not begin, and the error is Over. Without a deadline
  # around it, it has a limit of its own.
  def self.enforce(limit = LIMIT)
    left = Current.deadline ? Current.deadline - now : limit
    raise Over, "The time is over." unless left.positive?

    # Net::HTTP can wait for the rest of a chunk before it lets go, and the second timeout ends that wait.
    Timeout.timeout(left + 1) { Timeout.timeout(left) { yield } }
  end

  def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  private_class_method :now
end
