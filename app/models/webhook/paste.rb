# What a person pastes to make an event: the JSON body of a webhook.
class Webhook::Paste
  # As much as a form can bring, even when each character of it takes six bytes there. See BodyLimit.
  MAX_SIZE = 64.kilobytes
  TOO_LARGE = "The paste is larger than #{MAX_SIZE / 1.kilobyte} KB. A larger body has to come to the URL."

  def self.read(text)
    new(text).read
  end

  def initialize(text)
    # A form sends each line break as two characters.
    @text = text.to_s.delete_prefix("\uFEFF").gsub("\r\n", "\n").strip
  end

  # A Webhook as the sender would send it, or a Webhook::Unreadable with the reason why there is none.
  def read
    if @text.empty?
      unreadable "Paste a JSON body first."
    elsif @text.bytesize > MAX_SIZE
      unreadable TOO_LARGE, status: 413
    elsif (reading = Webhook::Reading.new("json", @text)).json?
      Webhook.new(body: @text, headers: { "content-type" => "application/json", "content-length" => @text.bytesize.to_s })
    elsif @text.match?(/\A[\[{"]/)
      unreadable reading.excess || "That is not JSON: #{parse_error}."
    else
      unreadable "That is not JSON."
    end
  end

  private
    def unreadable(reason, status: 422)
      Webhook::Unreadable.new(status, reason)
    end

    def parse_error
      JSON.parse(@text)
    rescue JSON::ParserError => error
      error.message.delete_suffix(".")
    end
end
