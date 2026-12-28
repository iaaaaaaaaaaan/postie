# Tells the open pages of a project, or of an event, to look again. The signal has no content, because each page has its
# own filters. A page that misses it looks again within 10 seconds, so a failure here never stops a webhook. The block
# finds whom to tell, and a failure in it does not stop one either.
module OpenPages
  def self.refresh
    Array(yield).compact.each { |thing| LiveChannel.broadcast_to thing, "refresh" }
  rescue => error
    Rails.logger.error "The open pages were not told of a change: #{error.class}"
  end
end
