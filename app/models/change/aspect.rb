# One thing that a change changed, such as a name: what it was, and what it is since.
class Change::Aspect < Data.define(:name, :label, :was, :is)
  # As a Change keeps them.
  module List
    class << self
      def dump(aspects)
        aspects.map { |aspect| aspect.to_h.transform_values { it.is_a?(Change::Side) ? it.to_h : it } }.to_json
      end

      def load(json)
        JSON.parse(json || "[]", symbolize_names: true).map do |aspect|
          Change::Aspect.new(**aspect, **aspect.slice(:was, :is).transform_values { Change::Side.new(**it) })
        end
      end
    end
  end

  NAMES = 10

  # The name of all of its kind: "retired_credential" for "retired_credential.url".
  def self.group(name) = name[/\A[^.]+/]

  # The connections that go with a source or a destination, and how many more when they are many.
  def self.of_connections(connections)
    return if connections.empty?

    names = connections.first(NAMES).map(&:name)
    names << "#{connections.size - NAMES} more" if connections.size > NAMES

    new(name: "connections", label: "Connections", was: Change::Side.word(names.to_sentence), is: Change::Side::NOTHING)
  end

  def group = self.class.group(name)
  def set? = was.nothing?
  def cleared? = is.nothing?

  # What the thing is, such as a Slack channel, and what its name is made of: its own name, the address of a person, or the
  # two ends of a connection.
  def kind? = name.in?(%w[ kind type ])
  def in_name? = name.in?(%w[ name email_address source_id destination_id ])

  # A yes or a no, such as paused, which has a word for each.
  def switch? = was.value == true || is.value == true

  # Whether there is no more to say of it than that it came, went or changed, at a thing of this name.
  def plain?(name) = [ was, is ].all? { it.nothing? || it.mere? || it.text == name }
end
