# Refreshes an open page once a second at most, however much changes, and every 10 seconds for the times on it.
class LiveChannel < ActionCable::Channel::Base
  extend Turbo::Streams::StreamName
  include Turbo::Streams::StreamName::ClassMethods

  periodically :refresh_if_changed, every: 1.second
  periodically :refresh, every: 10.seconds

  def subscribed
    # What changed before this page listened, at first or after a sleep, reached nobody.
    @changed = true

    if name = verified_stream_name_from_params
      stream_from(name) { @changed = true }
    else
      reject
    end
  end

  private
    def refresh_if_changed
      refresh if @changed
    end

    def refresh
      @changed = false
      transmit ApplicationController.helpers.turbo_stream_refresh_tag(method: :morph, scroll: :preserve)
    end
end
