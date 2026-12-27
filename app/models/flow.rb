# The steps of a transform, as a person changes them. A place is a list of steps: "top", the id of a case, or the id of
# a Route with ":otherwise".
class Flow
  attr_reader :kind, :steps

  # A flow for this kind of destination.
  def initialize(transform, kind)
    @kind = kind
    @steps = transform["steps"].deep_dup
    name_lists
  end

  def to_transform
    { "steps" => steps }
  end

  def destination
    Destination.find_kind(kind)
  end

  # What postie saves, without what only a person who still tries things out needs.
  def finished
    flow = self.class.new(to_transform, kind)
    flow.rules.each { |rule| rule.delete("was") }
    flow
  end

  def ==(other)
    other.is_a?(Flow) && kind == other.kind && finished.steps == other.finished.steps
  end

  def all_steps
    steps.flat_map { |step| [ step, *lists_in(step).flatten(1) ] }
  end

  def sends
    all_steps.select { |step| step["type"] == "send" }
  end

  # Filters and cases.
  def owners_of_rules
    all_steps.select { |step| step["type"] == "filter" } + cases
  end

  def rules
    owners_of_rules.flat_map { |owner| owner["rules"] }
  end

  def find(id)
    [ *all_steps, *cases ].find { |one| one["id"] == id }
  end

  def text_of(step)
    MessageText.new(step["fields"][destination.field])
  end

  def write_text(step, text)
    step["fields"][destination.field] = text.parts
    name_lists
  end

  # Whether a step in this list ends the run, so that none can follow.
  def self.ends?(steps)
    steps.any? { |step| step["type"].in?(%w[ send route ]) }
  end

  def add_step(type, place:, before: nil)
    list = steps_at(place)
    index = list.index { |step| step["id"] == before } || list.size
    step = new_step(type)
    step["otherwise"] = list.slice!(index..) if type == "route"
    list.insert(index, step)
    step
  end

  # The steps of "Everything else" stay when their Route goes.
  def remove_step(id)
    list = every_list.find { |steps| steps.any? { |step| step["id"] == id } } or return

    index = list.index { |step| step["id"] == id }
    list[index, 1] = list[index]["type"] == "route" ? list[index]["otherwise"] : []
  end

  def add_case(route_id, rules: [], label: "")
    added = { "id" => next_id("c"), "label" => label, "match" => "all", "rules" => rules, "steps" => [] }
    find(route_id)["cases"] << added
    add_step "send", place: added["id"]
    added
  end

  # What the first rules of the cases say about this field.
  def values_with_a_case(route_id, path)
    rules = find(route_id)["cases"].filter_map { |one| one["rules"].first }
    rules.select { |rule| rule["value"]["path"] == path }.flat_map { |rule| Array(rule["right"]) }
  end

  def remove_case(id)
    routes.each { |route| route["cases"].reject! { |one| one["id"] == id } }
  end

  private
    def routes
      steps.select { |step| step["type"] == "route" }
    end

    def cases
      routes.flat_map { |route| route["cases"] }
    end

    def lists_in(step)
      step["type"] == "route" ? [ *step["cases"].map { |one| one["steps"] }, step["otherwise"] ] : []
    end

    def every_list
      [ steps, *routes.flat_map { |route| lists_in(route) } ]
    end

    def steps_at(place)
      id, otherwise = place.split(":")
      if id == "top"
        steps
      else
        find(id)[otherwise ? "otherwise" : "steps"]
      end
    end

    def new_step(type)
      case type
      when "filter" then { "id" => next_id("s"), "type" => type, "match" => "all", "rules" => [] }
      when "route" then { "id" => next_id("s"), "type" => type, "cases" => [], "otherwise" => [] }
      when "send" then { "id" => next_id("s"), "type" => type, "fields" => { destination.field => [] } }
      else raise ArgumentError, "postie has no step #{type}"
      end
    end

    def next_id(letter)
      numbers = [ *all_steps, *cases ].map { |one| one["id"][/\d+\z/].to_i }
      "#{letter}#{numbers.max.to_i + 1}"
    end

    # The text for the items of a list stands in a field of its own on the page, which finds its list by this id. A list
    # that a person pasted has the one of the first.
    def name_lists
      lists = sends.flat_map { |step| text_of(step).lists }.map(&:part)
      named = lists.select { |list| list["id"] }.uniq { |list| list["id"] }
      free_ids = (1..).lazy.map { |number| "e#{number}" }.reject { |id| named.any? { |list| list["id"] == id } }
      free_ids.first(lists.size).zip(lists.reject { |list| named.any? { |one| one.equal?(list) } }) do |id, list|
        list["id"] = id if list
      end
    end
end
