module UsersHelper
  # A user has no page of their own, so what a person seldom does to one is in a menu.
  def user_menu(user)
    return if user == Current.user || user.owner? || !Current.user.changes_access?

    word, method = user.deactivated_at? ? [ "Reactivate", :delete ] : [ "Deactivate", :post ]
    render "ui/menu", title: "Actions for #{user.name}", more: true, align: :end, items: [ { label: word, href: user_deactivation_path(user), method:, aria: { label: "#{word} #{user.name}" } } ]
  end

  def hint_for_new_user(user)
    project = "They are added to #{Current.project.name} only." if many_projects?

    [ project, how_they_come_in(user) ].compact.join(" ").presence
  end

  def user_status(user)
    return :owner if user.owner?
    return :deactivated if user.deactivated_at?

    case user.sign_in_way
    when :sso, :password then :active
    when :password_link then :no_password
    else :locked_out
    end
  end

  private
    def how_they_come_in(user)
      if user.under_sso?
        "They sign in with SSO, with this address at your identity provider."
      elsif !ActionMailer::Base.perform_deliveries
        nil
      elsif many_projects?
        "Somebody who is new to postie gets a password link by mail."
      else
        "Postie mails a password link to this address."
      end
    end
end
