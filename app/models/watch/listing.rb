# The items in one answer of a watched URL, the newest first: the entries of a feed, or the objects of a list in other JSON.
# An answer that postie can read only in part raises Watch::Unreadable, so that nothing is missed without a word.
class Watch::Listing
  MOST = 2_000
  JSON_BEGINS = /\A(\xEF\xBB\xBF)?\s*[\[{"]/n

  class << self
    def of(body, items_path: nil, id_path: nil)
      body.b.match?(JSON_BEGINS) ? Json.new(body, items_path, id_path || "id") : Feed.new(body)
    end

    def unreadable(reason)
      raise Watch::Unreadable.new(reason, status: 200)
    end
  end

  # Whether a person has to say where its items are.
  def paths? = false

  def items
    items = read
    unreadable "The answer has #{items.size.to_fs(:delimited)} items, and postie reads at most #{MOST.to_fs(:delimited)}. Watch a URL that lists fewer." if items.size > MOST

    oldest_first?(items) ? items.reverse : items
  end

  private
    delegate :unreadable, to: :class

    # Feeds have the newest item first, and so do most APIs. Ids that are numbers and grow show a list that goes the other way.
    def oldest_first?(items)
      ids = items.map(&:id)
      ids.all?(/\A\d{1,20}\z/) && ids.map(&:to_i).each_cons(2).all? { |id, following| id < following }
    end
end
