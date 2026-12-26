module UsersHelper
  # A user has no page of their own, so what a person seldom does to one is in a menu.
  def user_menu(user)
    return if user == Current.user || user.owner? || Current.user.under_sso?

    word, method = user.deactivated_at? ? [ "Reactivate", :delete ] : [ "Deactivate", :post ]
    render "ui/menu", title: "Actions for #{user.name}", more: true, align: :end, items: [ { label: word, href: user_deactivation_path(user), method:, aria: { label: "#{word} #{user.name}" } } ]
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
end
