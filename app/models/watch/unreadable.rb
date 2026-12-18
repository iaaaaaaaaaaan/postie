# Why a check of a watched URL found no items, in words for a person.
class Watch::Unreadable < StandardError
  attr_reader :status, :retry_after

  def initialize(message, status: nil, retry_after: nil)
    super(message)
    @status, @retry_after = status, retry_after
  end
end
