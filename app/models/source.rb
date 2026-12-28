class Source < ApplicationRecord
  include Checks, Deletable, Intake, Nameable, NextStep, Recorded, Rotation

  FIRST_NAME = "Webhooks"

  belongs_to :project

  has_secure_token
  encrypts :token, deterministic: true
  encrypts :signing_secret
  records_changes(
    undoes: %i[ name kind deletes_at ],
    shows: %i[ signature_check ],
    skips: %i[ aws_account signing_secret_made_at ]
  )
  has_many :events
  has_many :connections
  has_many :staying_connections, -> { staying }, class_name: "Connection"
  has_many :refused_requests

  normalizes :kind, :signature_check, with: ->(key) { key.presence }
  normalizes :signing_secret, with: ->(secret) { secret.strip.presence }

  validates :kind, inclusion: { in: Kind::ALL.map(&:key), allow_nil: true }
  validates :kind, presence: true, if: -> { kind_was && events.exists? }
  validates :signature_check, inclusion: { in: Kind.signing.map(&:key), allow_nil: true }
  validates :signature_check, absence: true, if: -> { signature_check_changed? && sender&.signs_with_certificate? }
  validate :signing_secret_is_usable, on: :signing_secret

  before_create -> { self.kind ||= Kind::GENERIC.key }, if: -> { project.sources.staying.exists? }
  before_save :renew_signing_secret, if: -> { signature_check_changed? || kind_changed? }
  after_update :recheck_refused_requests, if: :check_changed?

  def goes_along
    connections.where(deletes_at: nil).includes(:source, :destination)
  end

  def belongings
    [ Delivery.where(connection: connections), events, refused_requests ]
  end

  def sender
    Kind.find(kind)
  end

  # Whether a person may leave it to the first webhook.
  def kind_open?
    kind_in_database.nil? && (persisted? || project.sources.staying.none?)
  end

  def given_name
    name unless name.in?([ FIRST_NAME, sender&.title ])
  end

  # The lock makes a webhook that starts the check wait.
  def change_setup(attributes)
    with_lock do
      assign_setup attributes
      save
    end
  end

  # The lock makes a first webhook wait.
  def change_sender(kind)
    with_lock do
      if events.exists?
        false
      else
        assign_setup kind:, name: given_name || Kind.find(kind)&.title || FIRST_NAME
        save!
      end
    end
  end

  def change_check(kind)
    with_lock do
      drop_signing_secret if kind.blank?
      update!(signature_check: kind)
    end
  end

  # Which kind of secret signs the webhooks.
  def checker
    Kind.find(signature_check)
  end

  def checks_certificate?
    checker.nil? && sender.present? && sender.signs_with_certificate?
  end

  def checks_signatures?
    checker.present? || checks_certificate?
  end

  def secret_waits?
    checker.nil? && signing_secret.present?
  end

  def signer
    checker || (sender if secret_waits?)
  end

  def signed_with_another?
    secret_waits? && last_from_sender&.headers&.key?(signer.signature.header) || false
  end

  private
    def assign_setup(attributes)
      assign_attributes(attributes)
      self.signature_check = nil if check_of_another_sender?
    end

    def check_of_another_sender?
      kind_changed? && signature_check != kind
    end

    def check_changed?
      saved_change_to_kind? || saved_change_to_signature_check? || saved_change_to_signing_secret?
    end

    def drop_signing_secret
      assign_attributes(signing_secret: nil, signing_secret_made_at: nil)
    end

    def signing_secret_is_usable
      if checker.nil?
        errors.add :base, "Turn on a signature check first."
      elsif signing_secret.nil?
        errors.add :base, "Paste the secret first."
      else
        flaw = checker.signature.flaw_in_secret(signing_secret)
        errors.add :base, flaw if flaw
      end
    end

    def renew_signing_secret
      if next_signer != signer_before
        self.signing_secret = next_signer&.signature&.new_secret
        self.signing_secret_made_at = (Time.current if next_signer)
        retired_credentials.secrets.each(&:destroy!)
      end
    end

    def signer_before
      Kind.find(signature_check_was) || (Kind.find(kind_was) if signing_secret_was)
    end

    def next_signer
      checker || (sender if new_sender_asks_for_a_secret?)
    end

    def new_sender_asks_for_a_secret?
      kind_changed? && sender&.form.present?
    end
end
