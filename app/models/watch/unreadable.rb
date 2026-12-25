# Why a check of a watched URL found no items, in words for a person.
class Watch::Unreadable < StandardError
  attr_reader :status, :retry_after, :lists, :asks_for_paths

  def initialize(message, status: nil, retry_after: nil, lists: [], asks_for_paths: false)
    super(message)
    @status, @retry_after, @lists, @asks_for_paths = status, retry_after, lists, asks_for_paths
  end
end
