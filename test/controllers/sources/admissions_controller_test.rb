require "test_helper"

class Sources::AdmissionsControllerTest < ActionDispatch::IntegrationTest
  test "create lets in the refused requests that pass now, once" do
    sign_in_as users(:one)
    source = sources(:github)
    source.update!(signature_check: "github")
    [ "1", "2", "hello" ].each { |body| source.receive(Webhook.new(body:)) }
    source.update!(signature_check: nil)

    assert_difference -> { source.events.count } => 2, -> { source.refused_requests.count } => -2 do
      2.times { post source_admission_path(source) }
    end

    assert_redirected_to source_path(source)
    assert_equal "None of the refused requests pass now.", flash[:alert]
  end

  test "create says how many it let in" do
    sign_in_as users(:one)
    source = sources(:github)
    source.update!(signature_check: "github")
    source.receive(Webhook.new(body: "1"))
    source.update!(signature_check: nil)

    post source_admission_path(source)

    assert_equal "Let 1 request in, oldest first.", flash[:notice]
  end
end
