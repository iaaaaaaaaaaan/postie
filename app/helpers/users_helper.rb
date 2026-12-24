module UsersHelper
  # A user has no page of their own, so what a person seldom does to one is in a menu.
  def user_actions(user)
    handles = { label: "Edit handles", href: edit_user_handles_path(user), aria: { label: "Edit handles of #{user.name}" } }
    return [ handles ] if user == Current.user || user.owner? || Current.user.under_sso?

    word, method = user.deactivated_at? ? [ "Reactivate", :delete ] : [ "Deactivate", :post ]
    [ handles, { label: word, href: user_deactivation_path(user), method:, aria: { label: "#{word} #{user.name}" } } ]
  end

  def user_status(user)
    if user.owner?
      ui_badge "Owner", tone: :info, icon: :person
    elsif user.deactivated_at?
      ui_badge "Deactivated", tone: :neutral, icon: :minus_circle
    else
      case user.sign_in_way
      when :sso, :password then ui_badge "Active", tone: :success, icon: :check_circle
      when :password_link then ui_badge "No password", tone: :info, icon: :info
      else ui_badge "Cannot sign in", tone: :warning, icon: :alert
      end
    end
  end
end
