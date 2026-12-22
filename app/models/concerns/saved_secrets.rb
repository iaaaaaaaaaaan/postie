# Secrets that a person pastes into a form. A saved one is never shown, so an empty field keeps it, and only the place that it
# was pasted for gets it. Whoever includes this says what is saved, which secrets are in use, and where they go:
#
#   saved_fields   the saved values by name, as the database has them
#   used_secrets   the names of the secrets in use
#   addresses      each URL that they go to, as it is now and as it is saved
module SavedSecrets
  extend ActiveSupport::Concern

  HIDDEN_USER = "Hidden like a password, because some services take a key here."

  included do
    validate :secrets_stay_in_their_place, on: :update
    after_save { pasted.clear }
  end

  class_methods do
    def takes_secret(name)
      define_method("#{name}=") do |value|
        next if value.blank?

        pasted << name.to_s
        super(value)
      end
    end
  end

  # A scheme, a host and a port, or nil when no request can go there.
  def self.place_of(url)
    uri = URI(url.to_s)
    [ uri.scheme, uri.hostname.downcase, uri.port ] if uri.is_a?(URI::HTTP) && uri.hostname.present?
  rescue URI::Error
    nil
  end

  # Whether the next save has the saved secret when nobody pastes another one.
  def keeps?(secret)
    saved?(secret) && !pasted?(secret) && !moved?
  end

  # Whether a person pasted one that is not saved yet. The form cannot show it, so they have to paste it again.
  def pasted?(secret)
    pasted.include?(secret.to_s)
  end

  private
    def pasted
      @pasted ||= Set.new
    end

    def saved?(secret)
      saved_fields[secret.to_s].present?
    end

    # Or a person could send the saved secrets to a place of their own, and read them there.
    def secrets_stay_in_their_place
      return unless moved?

      used_secrets.select { saved?(it) && !pasted?(it) }.each do |secret|
        errors.add(secret, "must be pasted again, because postie gives the saved one to no other place")
      end
    end

    # A URL that no request can go to is no place, and is refused as such.
    def moved?
      addresses.any? do |now, saved|
        place = place_of(now)
        place && place != place_of(saved)
      end
    end

    def place_of(url) = SavedSecrets.place_of(url)
end
