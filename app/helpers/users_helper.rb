module UsersHelper
  # Whether whoever looks at the page is one here.
  def admin?
    return @admin if defined? @admin

    @admin = Current.project.present? && Current.project.admins.include?(Current.user)
  end

  def user_title(user)
    user.full_name || user.email_address
  end

  # The address, where the title is a name.
  def user_subtitle(user)
    user.email_address if user.name != user.email_address
  end

  def waiting_since(user)
    signed_in = safe_join([ "signed in ", time_ago(user.sessions.map(&:created_at).max) ])
    safe_join [ user_subtitle(user), signed_in ].compact, " · "
  end

  # A user has no page of their own, so what a person seldom does to one is in a menu.
  def user_menu(user, admin:)
    return if user == Current.user || user.owner? || !admin?

    items = [ (change_of_rights(user, admin) unless user.deactivated?), removal_of(user) ]
    items << change_of_access(user) if Current.user.owner?
    actions_for user, items.compact
  end

  # With one project, the owner has no other page to deactivate them.
  def menu_of_waiting(user)
    actions_for user, [ change_of_access(user) ] if Current.user.owner? && !many_projects?
  end

  def word_of_provider(user)
    if !Current.user.owner? || !user.under_scim? || user.deactivated_at?
      nil
    elsif user.active_at_provider.nil?
      "They can sign in once your identity provider tells postie of them."
    elsif !user.active_at_provider
      "Your identity provider deactivated them, and only it can reactivate them."
    end
  end

  # For whoever may not. Where the owner is the only admin, nobody has seen the word yet.
  def who_changes_users
    if many_projects? || Current.project.admins.people.any?
      "Only an admin adds and removes users."
    else
      "Only the owner adds and removes users."
    end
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

  # What is not so for everybody, and the most important thing alone.
  def user_status(user, admin:)
    if user.owner?
      ui_status :owner
    elsif user.deactivated?
      ui_status :deactivated
    elsif user.sign_in_way.nil?
      ui_status :locked_out
    elsif admin
      ui_status :admin
    elsif user.sign_in_way == :password_link
      ui_status :no_password
    end
  end

  private
    def actions_for(user, items)
      render "ui/menu", title: "Actions for #{user.name}", more: true, align: :end, items:
    end

    def change_of_rights(user, admin)
      if admin
        { label: "Remove as admin", href: user_admin_path(user), method: :delete,
          aria: { label: "Remove as admin: #{user.name}" } }
      else
        { label: "Make admin", href: user_admin_path(user), method: :post,
          hint: "Admins add and remove users.", aria: { label: "Make admin: #{user.name}" } }
      end
    end

    def removal_of(user)
      label = many_projects? ? "Remove from #{Current.project.name}" : "Remove"
      { label:, href: user_path(user), method: :delete, aria: { label: "#{label}: #{user.name}" } }
    end

    # Nothing, where the identity provider alone deactivated them.
    def change_of_access(user)
      if user.deactivated_at?
        { label: "Reactivate", href: owner_user_deactivation_path(user), method: :delete,
          aria: { label: "Reactivate #{user.name}" } }
      elsif !user.deactivated?
        { label: "Deactivate", href: owner_user_deactivation_path(user), method: :post,
          hint: "They can no longer sign in.", aria: { label: "Deactivate #{user.name}" } }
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
