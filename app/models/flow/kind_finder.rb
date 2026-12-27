# Few keyboards have the "·" of "star · created". So what a person types for the kind of an event finds the one that has
# these words.
class Flow::KindFinder
  WORDS_OF_GITHUB = /\A(\w+)[\s.-]+(\w.*)\z/

  def initialize(source)
    @source = source
  end

  def find(words)
    return words if known.include?(words)

    known.find { |kind| bare(kind) == bare(words) } || not_seen_yet(words)
  end

  private
    def known
      @known ||= Event.where(source: @source).distinct.pluck(:topic).compact
    end

    def bare(words)
      words.downcase.split(/[\s·._-]+/).join(" ").strip
    end

    # A kind of GitHub that has not come yet has its action after the first word.
    def not_seen_yet(words)
      @source&.kind == "github" ? words.sub(WORDS_OF_GITHUB, '\1 · \2') : words
    end
end
