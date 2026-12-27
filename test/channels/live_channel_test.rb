require "test_helper"

class LiveChannelTest < ActionCable::Channel::TestCase
  test "only a name that postie signed is a stream" do
    subscribe signed_stream_name: "wire"
    assert subscription.rejected?

    subscribe signed_stream_name: LiveChannel.signed_stream_name(:wire)
    assert_has_stream "wire"
  end
end
