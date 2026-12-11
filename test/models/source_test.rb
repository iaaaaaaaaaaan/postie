require "test_helper"

class SourceTest < ActiveSupport::TestCase
  test "a source needs a name" do
    [ nil, "", " " ].each { |name| assert Source.new(name:).invalid?, name.inspect }
    assert Source.new(name: "github").valid?
  end

  test "each source gets its own token" do
    first, second = Array.new(2) { Source.create!(name: "github") }

    assert_operator first.token.size, :>=, 24
    assert_not_equal first.token, second.token
  end

  test "the database has no readable token, and still finds a source by its token" do
    source = Source.create!(name: "github")
    stored = Source.connection.select_value("SELECT token FROM sources WHERE id = #{source.id}")

    assert_no_match source.token, stored
    assert_equal source, Source.find_by(token: source.token)
  end
end
