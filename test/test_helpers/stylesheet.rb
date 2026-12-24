# Reads a stylesheet for the tests in test/design.
class Stylesheet
  Declaration = Data.define(:file, :line, :property, :value) do
    def inspect = "#{file}:#{line} #{property}: #{value}"
  end

  # Blanked before reading, because a brace, a colon or a semicolon in one of these is not syntax.
  COMMENT_STRING_OR_URL = %r{/\*.*?\*/|"(\\.|[^"\\\n])*"|'(\\.|[^'\\\n])*'|url\([^"')]*\)}m

  DECLARATION = /\A([\w-]+) ?: ?([^:"']*?) ?[;}]\z/ # No colon in a value, so if() is refused, although it is right CSS.
  AT_RULE = /\A@/
  SELECTOR = /\A(?![\w-]+ ?: ).+\{\z/ # "color: red &:hover {" is a declaration without its semicolon.
  NOTHING = /\A[;}]?\z/

  CLASS = /\.([a-z][\w-]*)/i
  CONDITION = /:has\([^()]*(\([^()]*\)[^()]*)*\)/ # What is asked there of another element is not what the block is about.

  attr_reader :file

  def self.all
    folder = Rails.root.join("app/assets/stylesheets")
    folder.glob("**/*.css").sort.map { |path| new(path.relative_path_from(folder).to_s, path.read) }
  end

  def initialize(file, css)
    @file = file
    @css = css.gsub(COMMENT_STRING_OR_URL) { it.gsub(/[^\n]/, " ") }
  end

  def declarations
    parts.filter_map { |line, text| Declaration.new(@file, line, $1, $2) if text =~ DECLARATION }
  end

  def classes
    parts.select { |_, text| text.end_with?("{") && !text.match?(AT_RULE) }.flat_map { |_, text| text.gsub(CONDITION, "").scan(CLASS).flatten }.uniq
  end

  def syntax_errors
    broken = parts.reject do |_, text|
      [ DECLARATION, AT_RULE, SELECTOR, NOTHING ].any? { it.match?(text) } && text.count("(") == text.count(")")
    end
    opened, closed = @css.count("{"), @css.count("}")

    errors = broken.map { |line, text| "#{@file}:#{line} #{text}" }
    errors << "#{@file} opens #{opened} blocks and closes #{closed}" if opened != closed
    errors
  end

  private
    # The stylesheet cut after each brace and semicolon, each part with the line where it starts.
    def parts
      line = 1
      @css.split(/(?<=[{};])/).map do |part|
        first_line = line + part[/\A\s*/].count("\n")
        line += part.count("\n")
        [ first_line, part.squish ]
      end
    end
end
