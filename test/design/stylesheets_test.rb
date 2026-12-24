require "test_helper"
require "test_helpers/stylesheet"

class StylesheetsTest < ActiveSupport::TestCase
  STYLESHEETS = Stylesheet.all
  DECLARATIONS = STYLESHEETS.flat_map(&:declarations).reject { it.file == "ui/tokens.css" }

  COLOR = /#|\b(rgba?|hsla?|hwb|lab|lch|oklab|oklch|color|color-mix)\(|(?<![\w-])(white|black|gr[ae]y|silver|red|orange|yellow|green|blue|purple|pink|brown|navy|teal)(?![\w-])/i

  SIZE = /\A(margin|padding|inset|top|right|bottom|left|width|height|min-|max-|inline-size|block-size|flex|grid|--)/i
  LENGTH = /(?![12]px)[\d.]+(px|rem|em|pt|ch|ex|lh|rlh)\b/i # A line of 1px or 2px is a drawing, not a size.

  test "every block is closed and every declaration ends" do
    assert_empty STYLESHEETS.flat_map(&:syntax_errors), "add the missing brace, parenthesis, semicolon or quote"
  end

  test "a color comes from tokens.css" do
    assert_empty DECLARATIONS.select { it.value.match?(COLOR) }, "use a --color-* of tokens.css"
  end

  test "a size comes from tokens.css, but for a line of 1px or 2px" do
    assert_empty DECLARATIONS.select { it.property.match?(SIZE) && it.value.match?(LENGTH) },
      "use a --space-* of tokens.css, or an --inset-* beside a border"
  end

  test "text takes its size and its line height from tokens.css" do
    assert_empty DECLARATIONS.select { it.property == "font-size" && !it.value.match?(/\Avar\(--text-[\w-]+\)\z/) }, "use a --text-* of tokens.css"
    assert_empty DECLARATIONS.select { it.property == "line-height" && !it.value.match?(/\Avar\(--line-[\w-]+\)\z/) }, "use a --line-* of tokens.css"
    assert_empty DECLARATIONS.select { it.property == "font" && it.value != "inherit" }, "use font-size and line-height"
  end

  test "a gap has the name of what it stands between" do
    gaps = DECLARATIONS.select { it.property.end_with?("gap") }

    assert_empty gaps.reject { |gap| gap.value.split.all? { it.match?(/\A(0|var\(--gap-[\w-]+\))\z/) } }, "use a --gap-* of tokens.css"
  end
end
