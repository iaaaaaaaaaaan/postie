# Tells the open pages of a stream to read themselves again. The signal has no content, because each page has its own
# filters, and a page that misses it reads itself again within a minute. So a failure here never stops a webhook.
module OpenPages
  def self.refresh(*streams)
    streams.each { Turbo::StreamsChannel.broadcast_refresh_to(it) }
  rescue => error
    Rails.logger.error "The open pages were not told of a change: #{error.class}"
  end
end
