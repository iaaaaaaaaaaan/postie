# Reads one answer, in the process that Watch::Listing starts for it and that has little of Rails. An answer that it can read
# only in part is unreadable, so that nothing is missed without a word.
class Watch::Listing::Reader
  MOST = 2_000
  SAMPLE = 2_000 # characters of the newest item, for a person to look at
  Entry = Watch::Listing::Entry
  JSON_BEGINS = /\A(\xEF\xBB\xBF)?\s*[\[{"]/n

  # Has the paths of the lists that the answer has at another place than the one to read.
  class Unreadable < StandardError
    attr_reader :lists

    def initialize(reason, lists: [])
      super(reason)
      @lists = lists
    end
  end

  class << self
    # The other end of Watch::Listing: a line of JSON with the paths, the answer after it, and a line of JSON with what is in it.
    def serve(input, output)
      items_path, id_path = JSON.parse(input.gets).values_at("items_path", "id_path")
      answer = input.binmode.read
      reader = answer.match?(JSON_BEGINS) ? Watch::Listing::Json.new(answer, items_path, id_path || "id") : Watch::Listing::Feed.new(answer)

      output.puts JSON.generate(reader.to_h)
    rescue StandardError => error
      output.puts JSON.generate({ error: "#{error.class} at #{error.backtrace.first}" }) # Its message can quote the answer.
    end
  end

  def to_h
    { **listed, asks_for_paths: paths? }
  rescue Unreadable => problem
    { problem: problem.message, lists: problem.lists, asks_for_paths: paths? }
  end

  private
    # Whether a person has to say where the items are. The answer tells once postie has tried to read them.
    def paths? = false

    def listed
      entries = read
      items = entries.uniq(&:id)
      items = items.reverse if oldest_first?(items)

      { items: items.map(&:deconstruct), repeats: entries.size - items.size, sample: (sample(items.first) if items.any?) }
    end

    def sample(item)
      JSON.pretty_generate(JSON.parse(item.body, decimal_class: JSON::Fragment)).truncate(SAMPLE)
    end

    def unreadable(reason, **)
      raise Unreadable.new(reason, **)
    end

    # Comes before anything is made of them.
    def limit(number)
      unreadable "The answer has #{with_commas number} items, and postie reads at most #{with_commas MOST}. Watch a URL that lists fewer." if number > MOST
    end

    def with_commas(number)
      number.to_s.gsub(/\d(?=(\d{3})+\z)/, '\0,')
    end

    # Feeds have the newest item first, and so do most APIs. Ids that are numbers and grow show a list that goes the other way.
    def oldest_first?(items)
      ids = items.map(&:id)
      ids.all?(/\A\d{1,20}\z/) && ids.map(&:to_i).each_cons(2).all? { |id, following| id < following }
    end
end
