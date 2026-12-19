# One item at a watched URL, with what its event holds.
class Watch::Item
  attr_reader :id, :payload, :body

  def initialize(id, payload)
    @id, @payload, @body = id, payload, JSON.generate(payload)
  end

  def key
    Digest::SHA256.hexdigest(id)
  end
end
