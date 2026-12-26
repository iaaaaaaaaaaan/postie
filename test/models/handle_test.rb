require "test_helper"

class HandleTest < ActiveSupport::TestCase
  test "each kind that mentions people has a handle, and a login that events have comes first" do
    assert_equal %w[ github slack discord ], Handle.kinds.keys
    Handle.kinds.each { |kind, definition| assert_match definition.format, definition.example, kind }
  end

  {
    "github" => [ %w[ mina mina-kim M1 ], [ "", "-mina", "mina--kim", "mi na", "a" * 80 ], "GitHub login is letters, digits and single dashes" ],
    "slack" => [ %w[ U024BE7LH W1A2B3 ], [ "mina", "u024be7lh", "U024>" ], "Slack member ID starts with U or W, like U024BE7LH" ],
    "discord" => [ %w[ 80351110224678912 ], [ "mina", "123", "&80351110224678912" ], "Discord user ID is 15 to 20 digits" ]
  }.each do |kind, (accepted, refused, message)|
    test "a #{kind} handle is what a message can mention a person by" do
      accepted.each { |name| assert handle(kind, name).valid?, name }
      refused.each do |name|
        assert handle(kind, name).invalid?, name
        assert_equal [ message ], handle(kind, name).tap(&:validate).errors.full_messages
      end
    end
  end

  test "a name written with an @ in front is the same name" do
    assert_equal "mina", handle("github", " @mina ").tap(&:save!).name
  end

  test "two people cannot have the same handle, whatever its case" do
    handle("github", "u024be7lh").save!

    assert_equal [ "GitHub login belongs to another person" ], handle("github", "U024BE7LH", users(:two)).tap(&:validate).errors.full_messages
    assert handle("slack", "U024BE7LH", users(:two)).valid?
  end

  test "a handle that another request saves at the same moment is changed, and not added twice" do
    user = users(:one)
    user.handles.load
    handle("github", "jun", User.find(user.id)).save!

    assert user.update_handles([ { kind: "github", name: "mina" } ])
    assert_equal [ "mina" ], user.handles.reload.map(&:name)
  end

  test "no handle is of a kind that mentions nobody" do
    [ "mail", "http", nil ].each { |kind| assert handle(kind, "mina").invalid?, kind.inspect }
  end

  test "the directory has the handles and the address of everyone, and says who is deactivated" do
    handle("github", "mina").save!
    handle("slack", "U024BE7LH").save!
    handle("github", "jun", users(:two)).save!
    users(:two).deactivate

    assert_equal [ { email: users(:one).email_address, "github" => "mina", "slack" => "U024BE7LH" }, { email: users(:two).email_address, deactivated: true, "github" => "jun" } ].to_set, Handle.directory.to_set
  end

  private
    def handle(kind, name, user = users(:one)) = Handle.new(user:, kind:, name:)
end
