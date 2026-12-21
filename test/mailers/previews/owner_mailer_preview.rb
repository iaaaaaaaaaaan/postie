# Preview all emails at http://localhost:3000/rails/mailers/owner_mailer
class OwnerMailerPreview < ActionMailer::Preview
  # Preview this email at http://localhost:3000/rails/mailers/owner_mailer/signed_in
  def signed_in
    OwnerMailer.signed_in(User.find_by!(owner: true), Time.current, "203.0.113.7", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)")
  end
end
