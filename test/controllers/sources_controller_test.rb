require "test_helper"

class SourcesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
  end

  test "index links to every source, by name" do
    get sources_path

    assert_equal [ [ "github", source_path(@source) ], [ "stripe", source_path(sources(:stripe)) ] ],
      css_select(".list a").map { |link| [ link.text, link["href"] ] }
    assert_select ".empty-state", false
    assert_select "nav [aria-current=page]", /Sources/
  end

  test "index without sources says what a source is for" do
    Source.delete_all

    get sources_path

    assert_select ".empty-state", /No sources yet.*receives webhooks/m
    assert_select "a[href=?]", new_source_path
  end

  test "create adds a source and leads to it" do
    assert_difference -> { Source.count } => 1 do
      post sources_path, params: { source: { name: "gitlab" } }
    end

    assert_redirected_to source_path(Source.find_by!(name: "gitlab"))
    assert_equal "Created gitlab.", flash[:notice]
  end

  test "create sets only the name" do
    post sources_path, params: { source: { name: "gitlab", token: "a chosen token" } }

    assert_not_equal "a chosen token", Source.find_by!(name: "gitlab").token
  end

  test "create without a name" do
    assert_no_difference -> { Source.count } do
      post sources_path, params: { source: { name: " " } }
    end

    assert_response :unprocessable_content
    assert_select "#source_name_error", "Name can't be blank"
  end

  test "show" do
    get source_path(@source)

    assert_select "h1", "github"
    assert_select "a[href=?]", edit_source_path(@source)
    assert_select ".code-block code", hook_url(@source.token)
  end

  test "show has the URL at the host that the user sees" do
    host! "postie.test:8080"
    post session_path, params: { email_address: users(:one).email_address, password: "password" }

    get source_path(@source)

    assert_select ".code-block code", "http://postie.test:8080/hooks/#{@source.token}"
  end

  test "show has the 10 latest events, and leads to all of them" do
    11.times { |number| @source.events.create!(body: number.to_s, headers: {}) }
    sources(:stripe).events.create!(body: '"stripe"', headers: {})

    get source_path(@source)

    assert_equal 10.downto(1).map(&:to_s), css_select(".log-row td:last-child").map(&:text)
    assert_select "a[href=?]", events_path(source_id: @source), "All events"
  end

  test "show without events says how to get one" do
    Event.delete_all

    get source_path(@source)

    assert_select ".empty-state", /No events yet.*Send a webhook/m
    assert_select "a", text: "All events", count: 0
  end

  test "update renames a source and keeps its token" do
    get edit_source_path(@source)
    assert_select "#source_name[value=github]"

    assert_no_changes -> { @source.reload.token } do
      patch source_path(@source), params: { source: { name: "gitlab" } }
    end

    assert_redirected_to source_path(@source)
    assert_equal "Renamed gitlab.", flash[:notice]
    assert_equal "gitlab", @source.reload.name
  end

  test "update without a name" do
    patch source_path(@source), params: { source: { name: "" } }

    assert_response :unprocessable_content
    assert_select "#source_name_error", "Name can't be blank"
    assert_equal "github", @source.reload.name
  end

  test "destroy deletes one source" do
    delete source_path(@source)

    assert_redirected_to sources_path
    assert_equal "Deleted github.", flash[:notice]
    assert_equal [ sources(:stripe) ], Source.all
  end
end
