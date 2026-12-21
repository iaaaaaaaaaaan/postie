# The fields of one event, under the paths that a message reads them by, such as body.sender.login. A * stands for any
# item of a list.
class Shape::Fields
  MOST = 2_000
  LONGEST = 255

  # Nil for an event with so many fields that postie could not keep them all.
  def self.of(envelope)
    fields = new(envelope)
    fields if fields.paths.size <= MOST
  end

  def initialize(envelope)
    @values, @silent = {}, Set.new
    envelope.slice(:body, :headers).each { |root, value| walk root.to_s, value }
  end

  def paths = @values.keys
  def [](path) = @values[path]
  def include?(path) = @values.key?(path)

  # Whether the sender left the field out. A null, an empty list or an empty object says that there is nothing to
  # tell this time, not that its fields are gone.
  def lack?(path)
    !include?(path) && !silent?(path)
  end

  private
    def walk(path, value)
      return if @values.size > MOST || path.length > LONGEST

      @values[path] = value unless @values.key?(path) && value.blank?
      case value
      when nil, [], {} then @silent << path
      when Array then value.each { walk "#{path}.*", it }
      when Hash then value.each { |key, inner| walk "#{path}.#{name_of(key)}", inner if readable?(key) }
      end
    end

    # As editor/model.js has it: a path joins its keys with dots, so a flow reads no key with a dot or without a name.
    def readable?(key) = key.present? && !key.match?(/[.\0]/)
    def name_of(key) = key.match?(/\A\d+\z/) ? "*" : key

    def silent?(path)
      return false if @silent.empty?

      while (cut = path.rindex("."))
        path = path[0...cut]
        return @silent.include?(path) if include?(path)
      end
    end
end
