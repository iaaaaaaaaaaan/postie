# How a sender checks a URL before it sends anything to it. postie answers as the documentation of the sender says.
#
#   says          what the sender does, for a person
#   asks          whether a request is that check, which no other sender sends
#   beats         whether a request says only that the sender still works. One of another sender can look the same.
#   answers       the Answer. It can depend on what the source has.
#   sample        the check as the sender sends it, or nil when a check leaves something behind: a secret or a subscription
#   verify_token  whether a person gives the sender the verify token of the source, which the check brings back
#   secret        whether the check brings the secret that the sender signs with
class Source::Handshake
  # The secret is one for the source to keep, and postie visits the confirm_url later.
  Answer = Data.define(:status, :note, :body, :headers, :secret, :confirm_url) do
    def initialize(note:, status: 200, body: "", headers: {}, secret: nil, confirm_url: nil)
      super(status:, note:, body:, headers: { "x-content-type-options" => "nosniff", **headers }, secret:, confirm_url:)
    end

    def passed?
      status == 200
    end
  end

  attr_reader :says

  def initialize(says:, asks:, answers:, beats: ->(_) { }, sample: nil, verify_token: false, secret: false)
    @says, @asks, @answers, @beats, @sample, @verify_token, @secret = says, asks, answers, beats, sample, verify_token, secret
  end

  def asks?(webhook)
    @asks.call(webhook)
  end

  def beats?(webhook)
    @beats.call(webhook)
  end

  def answer(webhook, source)
    Answer.new(**@answers.call(webhook, source))
  end

  def sample(source)
    Webhook.new(**@sample.call(source))
  end

  def sample?
    @sample.present?
  end

  def verify_token?
    @verify_token
  end

  def secret?
    @secret
  end
end
