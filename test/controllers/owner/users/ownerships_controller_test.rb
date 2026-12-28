require "test_helper"

class Owner::Users::OwnershipsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @dana, @theo = users(:one), users(:two)
    @theo.update!(full_name: "Theo Brandt")
    sign_in_as @dana
  end

  test "another person is the owner at once, and whoever was it stays an admin" do
    without_sso do
      assert_no_emails { post owner_user_ownership_path(@theo) }

      assert_redirected_to account_path
      assert_equal "Theo Brandt (two@example.com) is the owner now.", flash[:notice]
      assert_equal [ @theo ], User.where(owner: true)
      assert_equal [ @dana.id, @theo.id ].sort, projects(:main).admins.ids.sort
      assert_equal "one@example.com gave the ownership of postie to Theo Brandt", Change.last.sentence

      get owner_users_path
      assert_response :not_found
    end
  end

  test "with SSO on, the new owner gets a link for a password, and whoever was it is signed out" do
    @theo.update!(oidc_issuer: "https://idp.example.com", oidc_subject: "theo", password: nil)

    mail = capture_emails { post owner_user_ownership_path(@theo) }.sole

    assert_equal [ "two@example.com" ], mail.to
    assert_includes mail.text_part.decoded, "You are the owner of Postie, and the owner signs in with a password."
    assert_redirected_to new_session_path
    assert_equal "Theo Brandt (two@example.com) is the owner now. From now on you sign in with SSO.", flash[:notice]
    assert_empty @dana.sessions.reload

    password = "a long password"
    token = @theo.reload.password_reset_token
    patch password_path(token), params: { user: { password:, password_confirmation: password } }
    post session_path, params: { email_address: "two@example.com", password: }
    get owner_users_path
    assert_response :success
  end

  test "with SCIM on, whoever was the owner waits until the identity provider tells of them, whatever it said before" do
    with_scim do
      @theo.provision(active: true)
      @theo.sessions.create!(signed_in_with: :sso)

      post owner_user_ownership_path(@theo)
      assert_redirected_to new_session_path
      assert_equal "Theo Brandt (two@example.com) is the owner now. " \
        "You can sign in again once your identity provider has told Postie of you.", flash[:notice]
      assert_equal 1, @theo.sessions.count, "nobody signs the new owner out"

      @dana.reload.provision(active: true)
      assert @theo.reload.hand_over_to(@dana), "as on the server"
      assert_empty @theo.sessions.reload
      assert_not_predicate @theo, :active?

      @theo.provision(active: true)
      assert_predicate @theo, :active?
    end
  end

  test "nobody becomes the owner who cannot sign in, or who is it" do
    with_scim do
      @theo.provision(active: false)

      [ users(:deactivated), @theo, users(:no_password), @dana ].each do |user|
        post owner_user_ownership_path(user)
        assert_response :not_found
      end
    end
    assert_equal [ @dana ], User.where(owner: true)
  end

  test "the question says what the owner gives up, and how the two sign in from then on" do
    @theo.update!(password: nil)
    get users_path
    assert_equal [
      "There is one owner. From now on Theo Brandt deactivates users, and you no longer do. You stay an admin.",
      "The owner signs in with a password, so postie mails Theo Brandt a link to set one. " \
        "You are signed out now, and sign in with SSO from then on.",
      "Only Theo Brandt can make you the owner again."
    ], question

    Project.create!(name: "Payments")
    @theo.provision(active: true)
    without_mail { with_scim { get owner_users_path } }
    assert_equal [
      "There is one owner. From now on Theo Brandt makes projects and deactivates users, and you no longer do. " \
        "You stay an admin of your projects.",
      "The owner signs in with a password, and Theo Brandt has none yet. " \
        "You are signed out now. You can sign in again once your identity provider has told postie of you.",
      "Only Theo Brandt can make you the owner again."
    ], question
    assert_select "dialog .alert", /Postie cannot send mail/

    @theo.update!(password: "a long password")
    without_sso { get owner_users_path }
    assert_equal 2, question.size
  end

  test "for anybody but the owner there is no such address, also for an admin" do
    projects(:main).memberships.find_by!(user: @theo).update!(admin: true)
    sign_in_as @theo

    get users_path
    assert_select "dialog", false
    post owner_user_ownership_path(@theo)
    assert_response :not_found
    assert_equal [ @dana ], User.where(owner: true)
  end

  private
    def question
      css_select("dialog#ownership_user_#{@theo.id} .dialog-body > p").map { |words| words.text.squish }
    end
end
