# The checks that a sender makes of the URL before it sends webhooks. Each kind says what its sender asks, and how to answer.
module Source::Checks
  extend ActiveSupport::Concern

  included { has_many :url_checks }

  # Sends the check of the sender of this source, as its sender does.
  def check_url
    sender.handshake.sample(self).then { |webhook| answer_check webhook, sender, note: "Sent from this page." }
  end

  # The last check of the URL by its sender, while what came of it holds. A secret that came with one goes with the signature
  # check, and does not come back when a person picks the same sender again.
  def standing_url_check
    last = url_checks.where({ kind: }.compact).newest_first.first
    last unless last&.sender&.brings_secret? && signing_secret.nil?
  end

  # What a person gives the sender besides the URL. It goes with the URL, and nobody can work it out from the URL.
  def verify_token
    key = Rails.application.key_generator.generate_key("verify token of a source")
    OpenSSL::HMAC.hexdigest("SHA256", key, token).first(32)
  end

  private
    # The kind whose check of the URL a webhook is, when this source answers it. A source that does not know its sender yet
    # answers each kind, but one that needs its verify token, which only a source of that kind shows.
    def checked_by(webhook)
      kind = sender || Source::Kind.checking(webhook) || checker
      return unless handshake = kind&.handshake

      kind if handshake.beats?(webhook) || handshake.asks?(webhook) && (sender || !handshake.verify_token?)
    end

    # The lock makes a second check wait, so that the source takes the secret of one.
    def answer_check(webhook, kind, note: nil)
      with_lock("FOR NO KEY UPDATE") do
        answer = kind.handshake.answer(webhook, self)

        update!(signature_check: kind.key, signing_secret: answer.secret) if answer.secret
        url_checks.create!(
          kind: kind.key, request_method: webhook.request_method, status: answer.status, passed: answer.passed?,
          note: [ note, answer.note ].compact.join(" "), confirm_url: answer.confirm_url
        )
        url_checks.newest_first.offset(UrlCheck::KEPT).delete_all
        answer
      end
    end
end
