# What a person can make of a pill: its formats, each with its result in an event.
class MessageText::PillMenu
  # The pill that it makes, with the format that it adds, which goes ahead of some others.
  Choice = Data.define(:group, :title, :pill, :added, :ahead, :result)

  STYLES = {
    "datetime" => "Date and time in UTC",
    "date" => "Date only",
    "relative" => "Relative to when postie got it"
  }
  TIME = /\A\d{4}-\d\d-\d\d(T\d\d:\d\d(:\d\d(\.\d+)?)?(Z|[+-]\d\d:?\d\d)?)?\z/
  FIRST_SECOND = 1_000_000_000 # of a number that is a time and no count
  MOST_ITEMS = 10

  attr_reader :pill, :sample

  # A pill stands in a text, in the text for each item of a list, in a rule, or names a list. `list` is the path of the
  # list.
  def initialize(pill, destination:, sample:, events:, place: "text", list: nil)
    @pill = pill
    @destination = destination
    @sample = sample
    @events = events
    @place = place
    @list = list
  end

  def value
    results.first unless pill.mention?
  end

  def groups
    return [] if pill.mention? || pill.list?

    choices.zip(results.drop(1)).map { |choice, result| choice.with(result:) }.group_by(&:group)
  end

  # The addresses near the value, those for a person first.
  def urls
    @urls ||= addresses.sort_by { |path| [ near?(path) ? 0 : 1, for_people?(path), path.size ] }
  end

  private
    def choices
      @choices ||= [ *formats, *dates, *own_formats, *for_each ]
    end

    def formats
      offered.reject { |_, format| used_up?(format["fn"]) }.map { |title, format| choice(title, format) }
    end

    def offered
      case plain_value
      when Array then [ [ "Count", { "fn" => "count" } ], empty ]
      when String then [ first_characters, *first_line, *cuts, *cases, empty ]
      when Numeric then [ first_characters, empty ]
      else [ empty ]
      end
    end

    def first_characters
      [ "First 7 characters", { "fn" => "first", "n" => 7 } ]
    end

    def first_line
      [ [ "First line", { "fn" => "line" } ] ] if texts.any? { |text| text.match?(/[\r\n]/) }
    end

    def cuts
      after = shared_start.empty? ? "Text after…" : %(Text after "#{shared_start}")
      [
        [ after, { "fn" => "after", "find" => shared_start } ],
        [ "Text before the first space", { "fn" => "before", "find" => " " } ],
        [ "Replace…", { "fn" => "replace", "find" => "", "with" => "" } ]
      ]
    end

    def cases
      [
        [ "UPPER CASE", { "fn" => "upper" } ],
        [ "lower case", { "fn" => "lower" } ]
      ]
    end

    def empty
      [ "If empty, use…", { "fn" => "fallback", "value" => "none" } ]
    end

    # A person can use some twice, with another text each time.
    def used_up?(name)
      has?(name) && %w[ replace after before ].exclude?(name)
    end

    def dates
      return [] if !time? || has?("date")

      STYLES.map { |style, title| choice(title, { "fn" => "date", "style" => style }, "Date") }
    end

    # A link or a mention makes a rule match nothing, so a rule has no formats of the destination.
    def own_formats
      return [] if @destination.for_program? || @place == "rule" || markup.any?

      [ local_time, link ].compact
    end

    def local_time
      choice("Each reader's local time", { "fn" => "localTime" }, @destination.title) if time?
    end

    def link
      return if urls.empty? || !(plain_value.is_a?(String) || plain_value.is_a?(Numeric))

      format = { "fn" => "link", "url" => { "path" => urls.first, "fns" => [] } }
      choice("Link to #{Event::Fields.short(urls.first)}", format, @destination.title)
    end

    def for_each
      return [] unless @place == "text" && plain_value.is_a?(Array)

      most = MOST_ITEMS unless @destination.for_program?
      each = pill.for_each_item(most:)
      [ Choice.new(group: "List", title: "For each item, one line", pill: each, added: nil, ahead: nil, result: nil) ]
    end

    # A format of the text goes before one that ends in the markup of a chat.
    def choice(title, format, group = "Format")
      ahead = markup?(format) ? [] : Destination::CHAT_FORMATS
      index = pill.formats.index { |other| ahead.include?(other["fn"]) } || pill.formats.size
      formats = pill.formats.dup.insert(index, format)
      Choice.new(group:, title:, pill: pill.with_formats(formats), added: format, ahead:, result: nil)
    end

    def markup
      pill.formats.select { |format| markup?(format) }
    end

    def markup?(format)
      Destination::CHAT_FORMATS.include?(format["fn"])
    end

    def has?(name)
      pill.formats.any? { |format| format["fn"] == name }
    end

    # The first one is of the pill as it is.
    def results
      return [] unless sample

      @results ||= values_of([ pill, *choices.map(&:pill) ], [ sample ]).map(&:first)
    end

    def plain_value
      return @plain_value if defined?(@plain_value)

      @plain_value = sample && values_of([ pill ], [ sample ]).first.first
    end

    def texts
      @texts ||= values_of([ pill ], @events).first.grep(String)
    end

    def values_of(pills, events)
      Transform.values_in(events.map(&:envelope_json), pills.map { |one| { value: one.value, list: @list } })
    end

    def time?
      plain_value.is_a?(String) ? plain_value.match?(TIME) : plain_value.is_a?(Numeric) && plain_value >= FIRST_SECOND
    end

    # The longest start up to a "/" that at least half of the recent values have: refs/heads/ for the refs of pushes,
    # whatever the branch of this event.
    def shared_start
      @shared_start ||= starts.reverse.find { |start| shared?(start) }.to_s
    end

    def shared?(start)
      texts.count { |text| text.start_with?(start) } * 2 >= texts.size
    end

    def starts
      parts = plain_value.to_s.split("/", -1)
      (1...parts.size).map { |count| "#{parts.first(count).join("/")}/" }.without("/")
    end

    def addresses
      return [] unless sample

      fields = Event::Fields.new(sample)
      all = @list ? fields.of_items(@list) : fields.all
      all.select { |field| field.value.is_a?(String) && field.value.match?(%r{\Ahttps?://}) }.map(&:path)
    end

    def near?(path)
      path.rpartition(".").first == pill.path.rpartition(".").first
    end

    def for_people?(path)
      case path
      when /html_url\z|\Aevent\.link\z/ then 0
      when /(\A|\.)url\z/ then 1
      else 2
      end
    end
end
