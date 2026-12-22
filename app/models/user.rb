class User < ApplicationRecord
  include Recorded

  has_secure_password validations: false, reset_token: { expires_in: 24.hours }
  has_many :sessions, dependent: :destroy
  has_many :handles, dependent: :destroy, autosave: true

  before_validation { handles.target.each { |handle| handle.mark_for_destruction if handle.name.blank? } } # a form clears it

  records_changes names: %i[ email_address ], shows: %i[ deactivated_at ], hides: %i[ password_digest oidc_subject ], skips: %i[ oidc_issuer owner full_name ]

  generates_token_for(:password_reset, expires_in: 24.hours) { [ password_salt&.last(10), updated_at ] }

  normalizes :email_address, with: ->(e) { e.strip.downcase }

  validates :email_address, format: { with: URI::MailTo::EMAIL_REGEXP }, uniqueness: true
  validates :password, presence: true, on: :set_password
  validates :password, length: { minimum: 12 }, confirmation: true, allow_nil: true
  validate { errors.add(:password, :password_too_long) if password && password.bytesize > MAX_PASSWORD_LENGTH_ALLOWED }
  validates :deactivated_at, absence: true, if: :owner?

  scope :active, -> { where(deactivated_at: nil) }
  scope :with_password, -> { where.not(password_digest: nil) }

  # Everyone but the owner, which is outside SSO and SCIM, so the identity provider neither sees it nor changes it.
  scope :people, -> { where(owner: false) }

  # The owner is an account, not a person, that a group mailbox can hold. It comes when none exists, also after SCIM made
  # users. The address of a user is taken, so a person never becomes the owner.
  def self.create_owner(email_address:, password:)
    new(email_address:, password:, owner: true).save!(context: :set_password) unless exists?(owner: true)
  end

  # SSO never finds the owner. A user that it finds has SSO in place of a password from then on, so the password goes, and
  # every password link out there with it. The full name comes from the identity provider at each sign-in, and stays when
  # it sends none.
  def self.find_or_link_by_oidc(issuer:, subject:, email_address:, email_verified:, full_name: nil)
    transaction do
      user = if linked = people.lock.find_by(oidc_issuer: issuer, oidc_subject: subject)
        linked unless linked.deactivated_at?
      elsif email_verified.to_s != "false"
        # postie takes the address from its one issuer, unless the issuer says that it has not verified it. Some identity
        # providers send no email_verified, and some send it as a string. A first sign-in of the same subject can link the
        # user while this lookup waits for the lock.
        people.active.lock.find_by(email_address:, oidc_subject: nil) || people.active.lock.find_by(oidc_issuer: issuer, oidc_subject: subject)
      end

      user&.tap { Current.set(actor: user) { user.update!(oidc_issuer: issuer, oidc_subject: subject, password: nil, **{ full_name: }.compact_blank) } }
    end
  end

  # With SSO on, everyone but the owner signs in with SSO alone, and only the owner adds, deactivates or reactivates users.
  def under_sso?
    !owner? && Rails.configuration.x.oidc.issuer.present?
  end

  # How the user signs in: with :sso, with their :password, by a :password_link that sets one, or nil when no way is open.
  # Under SSO, postie refuses a password and sends no link, and SSO does not find a user that another issuer linked.
  def sign_in_way
    return if deactivated_at?

    if under_sso?
      :sso if oidc_issuer.in?([ nil, Rails.configuration.x.oidc.issuer ])
    else
      password_digest? ? :password : :password_link
    end
  end

  # A handle for every kind, as a form needs them, with those that the user does not have yet.
  def handle_of_each_kind
    Handle.kinds.keys.map { handle_of(it) }
  end

  # By kind and not by row, since another tab may have saved or removed the rows that a form shows.
  def handles_attributes=(attributes)
    attributes = attributes.values if attributes.respond_to?(:values)
    attributes.each { |handle| handle_of(handle[:kind]).name = handle[:name] }
  end

  # When another request saves a handle at the same moment, the second try finds it. The first one must not end a
  # transaction around it.
  def update_handles(attributes)
    transaction(requires_new: true) { update(handles_attributes: attributes) }
  rescue ActiveRecord::RecordNotUnique
    reload.update(handles_attributes: attributes)
  end

  def deactivate
    with_lock do
      update!(deactivated_at: Time.current) unless deactivated_at?
      sessions.destroy_all
    end
  end

  def reactivate
    update!(deactivated_at: nil)
  end

  # As the identity provider asks through SCIM: this address, and whether the person may sign in. A new user is saved.
  def provision(email_address: self.email_address, active: deactivated_at.nil?)
    transaction do
      update!(email_address:)
      active ? reactivate : deactivate
    end
  end

  # What postie calls the user: the full name with the email address after it, or the address alone when there is no
  # other name. Two people can have one name, and a person can pick their own, so only the address tells them apart. A
  # page that shows the address beside the full name anyway, or that names the user to themselves, shows the full name.
  def name = full_name.in?([ nil, email_address ]) ? email_address : "#{full_name} (#{email_address})"

  # The log knows that a person has no access, and since when from its own line.
  def setup_values
    { **super, "deactivated_at" => deactivated_at? || nil, **handles.reject(&:new_record?).to_h { [ "handle.#{it.kind}", it.name ] } }
  end

  def side_of(name, value)
    case name
    when "deactivated_at" then value ? Change::Side.whole(true, "deactivated") : Change::Side.whole(nil, "active")
    when "oidc_subject" then value ? Change::Side.word("linked") : super
    when /\Ahandle\./ then value ? Change::Side.whole(value) : Change::Side::NOTHING
    else super
    end
  end

  def put_back(values)
    handles = values.select { |name, _| name.start_with?("handle.") }

    (values["deactivated_at"] ? deactivate : reactivate) if values.key?("deactivated_at")
    handles.empty? || update_handles(handles.map { |name, value| { kind: name.delete_prefix("handle."), name: value.to_s } })
  end

  def refusal_for(person, values)
    return unless values.key?("deactivated_at")

    if person.under_sso? then "Only the owner deactivates or reactivates users while SSO is on."
    elsif values["deactivated_at"] && owner? then "The owner cannot be deactivated."
    elsif values["deactivated_at"] && person == self then "You cannot deactivate yourself."
    end
  end

  private
    def handle_of(kind)
      handles.find { it.kind == kind } || handles.build(kind:)
    end
end
