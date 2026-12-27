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

  test "a press after the old secret stopped lets nothing in, and is not offered again" do
    sign_in_as users(:one)
    source = sources(:github)
    source.update!(signature_check: "github")
    source.paste_signing_secret("wrong")
    source.receive(Source::GithubSignature.sign(Webhook.new(body: "{}"), "right"))
    source.paste_signing_secret("right")
    source.paste_signing_secret("new", keep: 1.hour)

    travel 1.hour + 1.second
    get source_path(source)
    assert_select "button", "Let 1 in"

    post source_admission_path(source)
    follow_redirect!
    assert_select ".alert", "None of the refused requests pass now."
    assert_select "button", text: "Let 1 in", count: 0
  end
end
