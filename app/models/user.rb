class User < ApplicationRecord
  include Recorded

  has_secure_password validations: false, reset_token: { expires_in: 24.hours }
  has_many :sessions, dependent: :destroy
  has_many :drafts
  has_many :memberships
  has_many :projects, through: :memberships

  records_changes undoes: %i[ deactivated_at ], shows: %i[ email_address active_at_provider ], skips: %i[ oidc_issuer owner full_name ]

  generates_token_for(:password_reset, expires_in: 24.hours) { [ password_salt&.last(10), updated_at ] }

  normalizes :email_address, with: ->(e) { e.strip.downcase }

  validates :email_address, format: { with: URI::MailTo::EMAIL_REGEXP }, uniqueness: true
  validates :password, presence: true, on: :set_password
  validates :password, length: { minimum: 12 }, confirmation: true, allow_nil: true
  validate { errors.add(:password, :password_too_long) if password && password.bytesize > MAX_PASSWORD_LENGTH_ALLOWED }
  validate :access_may_change, if: :deactivated_at_changed?

  after_update -> { sessions.destroy_all }, unless: :active?

  scope :by_name, -> { order(Arel.sql("full_name COLLATE NOCASE NULLS LAST"), :email_address) }
  scope :with_password, -> { where.not(password_digest: nil) }

  # Those who may sign in. With SCIM on, the identity provider has to say so of everyone but the owner.
  def self.active
    allowed = where(deactivated_at: nil)

    if scim?
      allowed.where("users.owner OR users.active_at_provider")
    else
      allowed
    end
  end

  def self.scim?
    Rails.configuration.x.scim.token.present?
  end

  # Everyone but the owner, which is outside SSO and SCIM, so the identity provider neither sees it nor changes it.
  scope :people, -> { where(owner: false) }

  # Of whom the provider told postie, and whom it did not delete since.
  scope :known_to_provider, -> { people.where.not(active_at_provider: nil) }

  # Those who signed in, and whom nobody added to a project yet. They wait no more when their session is over.
  scope :waiting, -> { people.where.missing(:memberships).where(id: Session.live.select(:user_id)) }

  # SSO never finds the owner. A user that it finds has SSO in place of a password from then on, so the password goes, and
  # every password link out there with it. The full name comes from the identity provider at each sign-in, and stays when
  # it sends none.
  def self.find_or_create_by_oidc(issuer:, subject:, email_address:, email_verified:, full_name: nil)
    transaction do
      user = if linked = people.lock.find_by(oidc_issuer: issuer, oidc_subject: subject)
        linked if linked.active?
      elsif email_verified.to_s != "false"
        # postie takes the address from its one issuer, unless the issuer says that it has not verified it. Some identity
        # providers send no email_verified, and some send it as a string.
        people.active.lock.find_by(email_address:, oidc_subject: nil) || newcomer(email_address)
      end

      actor = user&.new_record? ? "SSO" : user
      user&.tap { Current.set(actor:) { user.update!(oidc_issuer: issuer, oidc_subject: subject, password: nil, **{ full_name: }.compact_blank) } }
    end
  end

  # Nobody, when the address is taken. Whoever has it may not come in, or came as somebody else.
  def self.newcomer(email_address)
    user = new(email_address:)
    user if user.active? && user.valid?
  end
  private_class_method :newcomer

  # Whose name and end they decide on.
  def projects_to_run
    if owner?
      Project.all
    else
      projects.where(memberships: { admin: true })
    end
  end

  # With SSO on, everyone but the owner signs in with SSO alone.
  def under_sso?
    !owner? && Rails.configuration.x.oidc.issuer.present?
  end

  # With SCIM on, the identity provider says of everyone but the owner whether they may sign in.
  def under_scim?
    !owner? && User.scim?
  end

  # How the user signs in: with :sso, with their :password, by a :password_link that sets one, or nil when no way is open.
  # Under SSO, postie refuses a password and sends no link, and SSO does not find a user that another issuer linked.
  def sign_in_way
    return unless active?

    if under_sso?
      :sso if oidc_issuer.in?([ nil, Rails.configuration.x.oidc.issuer ])
    else
      password_digest? ? :password : :password_link
    end
  end

  def active?
    deactivated_at.nil? && (active_at_provider? || !under_scim?)
  end

  def deactivated?
    deactivated_at? || deactivated_by_provider?
  end

  # The owner cannot take that back, as the provider cannot take back what the owner did.
  def deactivated_by_provider?
    under_scim? && active_at_provider == false
  end

  def deactivate
    with_lock do
      update!(deactivated_at: Time.current) unless deactivated_at?
    end
  end

  def reactivate
    update!(deactivated_at: nil)
  end

  # postie has one owner, so both change at once. Whoever was the owner stays an admin where they are. postie does not
  # hear what the identity provider says of an owner, so its last word would be an old one when they are no owner any more.
  def hand_over_to(heir)
    transaction do
      [ self, heir ].each(&:lock!)

      if owner? && !heir.owner? && heir.active?
        update!(owner: false)
        heir.update!(owner: true)
        heir.update_columns(active_at_provider: nil)
        heir.memberships.update_all(admin: true)
        Change.record(heir, "updated", { "owner" => [ false, true ] })
      end
    end
  end

  # As the identity provider asks through SCIM: this address, and whether the person may sign in. A new user is saved.
  def provision(email_address: self.email_address, active: active_at_provider)
    update!(email_address:, active_at_provider: active)
  end

  # What postie calls the user: the full name with the email address after it, or the address alone when there is no
  # other name. Two people can have one name, and a person can pick their own, so only the address tells them apart. A
  # page that shows the address beside the full name anyway, or that names the user to themselves, shows the full name.
  def name = full_name.in?([ nil, email_address ]) ? email_address : "#{full_name} (#{email_address})"

  # The full name alone, unless it reads like that of somebody else, or like an address or a program.
  def name_in_log
    mine = as_read(full_name)
    taken = [ "postie", "scim", "sso", *User.where.not(id:).pluck(:full_name).map { |name| as_read(name) } ]

    mine.empty? || mine.include?("@") || mine.in?(taken) ? name : full_name
  end

  private
    # Without what nobody sees, such as a space of no width.
    def as_read(name)
      name.to_s.unicode_normalize(:nfkc).gsub(/[[:space:]\p{Cf}]/, "").downcase
    end

    def access_may_change
      if Current.user && !Current.user.owner?
        errors.add(:base, "Only the owner deactivates or reactivates users.")
      elsif deactivated_at? && owner?
        errors.add(:base, "The owner cannot be deactivated.")
      end
    end
end
