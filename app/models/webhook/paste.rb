class Webhook::Paste
  # A form can bring no more, as each character can take six bytes there. See BodyLimit.
  MAX_SIZE = 64.kilobytes
  TOO_LARGE = "The paste is larger than #{MAX_SIZE / 1.kilobyte} KB. A larger body has to come to the URL."

  def self.read(text)
    new(text).read
  end

  def initialize(text)
    @text = text.to_s.delete_prefix("\uFEFF").gsub("\r\n", "\n").strip
    @reading = Webhook::Reading.new("json", @text)
  end

  def read
    if @text.empty?
      Webhook::Unreadable.new(422, "Paste a JSON body first.")
    elsif @text.bytesize > MAX_SIZE
      Webhook::Unreadable.new(413, TOO_LARGE)
    elsif @reading.json?
      webhook
    elsif @reading.like_json?
      Webhook::Unreadable.new(422, @reading.excess || "That is not JSON: #{parse_error}.")
    else
      Webhook::Unreadable.new(422, "That is not JSON.")
    end
  end

  private
    def webhook
      Webhook.new(
        body: @text,
        headers: { "content-type" => "application/json", "content-length" => @text.bytesize.to_s }
      )
    end

    def parse_error
      JSON.parse(@text)
    rescue JSON::ParserError => error
      error.message.delete_suffix(".")
    end
end
