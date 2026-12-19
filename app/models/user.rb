class User < ApplicationRecord
  include Recorded

  has_secure_password validations: false, reset_token: { expires_in: 24.hours }
  has_many :sessions, dependent: :destroy
  has_many :handles, dependent: :destroy, autosave: true

  before_validation { handles.target.each { |handle| handle.mark_for_destruction if handle.name.blank? } } # a form clears it

  records_changes names: %i[ email_address ], shows: %i[ deactivated_at ], hides: %i[ password_digest oidc_subject ], skips: %i[ oidc_issuer ]

  generates_token_for(:password_reset, expires_in: 24.hours) { [ password_salt&.last(10), updated_at ] }

  normalizes :email_address, with: ->(e) { e.strip.downcase }

  validates :email_address, format: { with: URI::MailTo::EMAIL_REGEXP }, uniqueness: true
  validates :password, presence: true, on: :set_password
  validates :password, length: { minimum: 12 }, confirmation: true, allow_nil: true
  validate { errors.add(:password, :password_too_long) if password && password.bytesize > MAX_PASSWORD_LENGTH_ALLOWED }

  scope :active, -> { where(deactivated_at: nil) }
  scope :with_password, -> { where.not(password_digest: nil) }

  def self.create_first(email_address:, password:)
    new(email_address:, password:).save!(context: :set_password) unless exists?
  end

  def self.find_or_link_by_oidc(issuer:, subject:, email_address:, email_verified:)
    transaction do
      if user = lock.find_by(oidc_issuer: issuer, oidc_subject: subject)
        user unless user.deactivated_at?
      elsif email_verified == true
        # A first sign-in of the same subject can link the user while this lookup waits for the lock.
        active.lock.find_by(email_address:, oidc_subject: nil)&.tap { |user| Current.set(actor: user) { user.update!(oidc_issuer: issuer, oidc_subject: subject) } } ||
          active.lock.find_by(oidc_issuer: issuer, oidc_subject: subject)
      end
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

  def name = email_address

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
    "You cannot deactivate yourself." if person == self && values["deactivated_at"]
  end

  private
    def handle_of(kind)
      handles.find { it.kind == kind } || handles.build(kind:)
    end
end
