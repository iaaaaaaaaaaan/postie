# The items in one answer of a watched URL, the newest first: the entries of a feed, or the objects of a list in other JSON.
# An answer that postie can read only in part raises Watch::Unreadable, so that nothing is missed without a word.
class Watch::Listing
  MOST = 2_000
  TIME_LIMIT = 5.seconds # to read what has arrived, because a small document can be a lot of work
  JSON_BEGINS = /\A(\xEF\xBB\xBF)?\s*[\[{"]/n

  class << self
    def of(body, items_path: nil, id_path: nil)
      body.b.match?(JSON_BEGINS) ? Json.new(body, items_path, id_path || "id") : Feed.new(body)
    end

    def unreadable(reason)
      raise Watch::Unreadable.new(reason, status: 200)
    end
  end

  # Whether a person has to say where its items are. The answer tells once postie has tried to read them.
  def paths? = false

  def items
    @items ||= Timeout.timeout(TIME_LIMIT) do
      entries = read
      items = entries.uniq(&:id)
      @repeats = entries.size - items.size

      oldest_first?(items) ? items.reverse : items
    end
  rescue Timeout::Error
    unreadable "postie could not read the answer within #{TIME_LIMIT.inspect}. Watch a URL that lists less."
  end

  # What a person has to know about the items, or nil.
  def remark
    case @repeats
    when 0 then nil
    when 1 then "1 entry has the id of another one, so postie leaves it out."
    else "#{@repeats} entries have the id of another one, so postie leaves them out."
    end
  end

  private
    delegate :unreadable, to: :class

    # Comes before anything is made of them.
    def limit(number)
      unreadable "The answer has #{number.to_fs(:delimited)} items, and postie reads at most #{MOST.to_fs(:delimited)}. Watch a URL that lists fewer." if number > MOST
    end

    # Feeds have the newest item first, and so do most APIs. Ids that are numbers and grow show a list that goes the other way.
    def oldest_first?(items)
      ids = items.map(&:id)
      ids.all?(/\A\d{1,20}\z/) && ids.map(&:to_i).each_cons(2).all? { |id, following| id < following }
    end
end
