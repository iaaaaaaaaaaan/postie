module UsersHelper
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
