# Tells the open pages of a stream to refresh. The signal has no content, because each page has its own filters. A page
# that misses it refreshes within 10 seconds, so a failure here never stops a webhook.
module OpenPages
  def self.refresh(*streams)
    streams.each { Turbo::StreamsChannel.broadcast_refresh_to(it) }
  rescue => error
    Rails.logger.error "The open pages were not told of a change: #{error.class}"
  end
end
