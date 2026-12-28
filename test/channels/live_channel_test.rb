require "test_helper"

class LiveChannelTest < ActionCable::Channel::TestCase
  setup do
    @project = projects(:main)
    stub_connection current_user: users(:two)
  end

  test "only a name that postie signed is a stream" do
    [ @project.to_gid_param, LiveChannel.signed_stream_name("everybody") ].each do |name|
      subscribe signed_stream_name: name
      assert subscription.rejected?
    end

    subscribe_to @project
    assert_has_stream_for @project

    subscribe_to events(:push)
    assert_has_stream_for events(:push)
  end

  test "somebody in the project hears one signal of a change, and goes on listening" do
    subscribe_to @project

    3.times { subscription.send(:refresh_if_changed) }

    assert_equal 1, transmissions.size
    assert_has_stream_for @project
  end

  test "somebody who is not in the project hears nothing of it, nor of its events" do
    users(:two).memberships.destroy_all

    [ @project, events(:push), Event.new(id: 0) ].each do |thing|
      subscribe_to thing
      assert subscription.rejected?, thing.class.name
    end
  end

  test "somebody hears that they were added to a project, and nobody else hears it" do
    subscribe_to users(:one)
    assert subscription.rejected?

    subscribe_to users(:two)
    assert_has_stream_for users(:two)
    Membership.where(user: users(:two)).delete_all
    assert_broadcasts(LiveChannel.broadcasting_for(users(:two)), 1) do
      users(:two).memberships.create!(project: @project)
    end
  end

  {
    "leaves the project" => ->(user) { user.memberships.destroy_all },
    "is deactivated" => ->(user) { user.deactivate }
  }.each do |what, happens|
    test "the open page of somebody who #{what} is told each second until it has left, and hears nothing else" do
      subscribe_to @project
      happens.call users(:two)

      3.times { subscription.send(:refresh_if_changed) }

      assert_equal 3, transmissions.size
      assert_no_streams
    end
  end

  private
    def subscribe_to(thing)
      subscribe signed_stream_name: LiveChannel.signed_stream_name(thing)
    end
end
