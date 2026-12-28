module UsersHelper
  # A user has no page of their own, so what a person seldom does to one is in a menu.
  def user_menu(user)
    return if user == Current.user || user.owner? || Current.user.under_sso?

    items = []
    items << removal_of(user) if many_projects? || !Current.user.owner?
    items << change_of_access(user) if Current.user.owner?
    render "ui/menu", title: "Actions for #{user.name}", more: true, align: :end, items:
  end

  # In a postie with one project, the owner reads all about its users in one place.
  def changes_of_users_button(variant: :ghost)
    if Current.user.owner? && !many_projects?
      ui_button "Changes", href: owner_changes_path, variant:
    else
      changes_button "user", variant:
    end
  end

  def removed_in_words(user)
    many_projects? ? "Removed #{user.name} from #{Current.project.name}." : "Removed #{user.name}."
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
    def removal_of(user)
      label = many_projects? ? "Remove from #{Current.project.name}" : "Remove"
      { label:, href: user_path(user), method: :delete, aria: { label: "#{label}: #{user.name}" } }
    end

    def change_of_access(user)
      if user.deactivated_at?
        { label: "Reactivate", href: user_deactivation_path(user), method: :delete,
          aria: { label: "Reactivate #{user.name}" } }
      else
        { label: "Deactivate", href: user_deactivation_path(user), method: :post,
          hint: ("They can no longer sign in." if many_projects?), aria: { label: "Deactivate #{user.name}" } }
      end
    end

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
