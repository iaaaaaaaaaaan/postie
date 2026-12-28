# Preview all emails at http://localhost:3000/rails/mailers/alert_mailer
class AlertMailerPreview < ActionMailer::Preview
  # Preview this email at http://localhost:3000/rails/mailers/alert_mailer/alert
  def alert
    AlertMailer.alert Alert.new(
      membership: Membership.admins.first,
      title: "#billing does not take what postie sends",
      sentences: [
        "Nothing is at this URL. Someone removed the webhook, or a part of the URL is wrong.",
        "postie keeps what fails for 30 days. After the repair, send it again with one press."
      ],
      link_text: "Repair it in postie",
      url: root_url
    )
  end
end
