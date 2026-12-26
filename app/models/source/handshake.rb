# How a sender checks a URL before it sends anything to it. postie answers as the documentation of the sender says.
#
#   says      what the sender does, for a person
#   asks      whether a request is that check, which no other sender sends
#   answers   the Answer
class Source::Handshake
  # postie visits the confirm_url later.
  Answer = Data.define(:status, :note, :confirm_url) do
    def initialize(note:, status: 200, confirm_url: nil) = super

    def passed?
      status == 200
    end
  end

  attr_reader :says

  def initialize(says:, asks:, answers:)
    @says, @asks, @answers = says, asks, answers
  end

  def asks?(webhook)
    @asks.call(webhook)
  end

  def answer(webhook)
    Answer.new(**@answers.call(webhook))
  end
end
