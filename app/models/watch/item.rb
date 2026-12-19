# One item at a watched URL, with the JSON that its event holds.
class Watch::Item < Data.define(:id, :body)
  def key
    Digest::SHA256.hexdigest(id)
  end
end
