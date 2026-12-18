# One item at a watched URL. Its event holds the payload, which the block makes only for an item that somebody reads.
class Watch::Item
  attr_reader :id

  def initialize(id, &payload)
    @id, @make = id, payload
  end

  def key
    Digest::SHA256.hexdigest(id)
  end

  def payload
    @payload ||= @make.call
  end

  def body
    JSON.generate(payload)
  end
end
