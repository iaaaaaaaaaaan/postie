require "test_helper"

class StylesheetsTest < ActiveSupport::TestCase
  FOLDER = Rails.root.join("app/assets/stylesheets")
  STYLESHEETS = FOLDER.glob("**/*.css").to_h { [ it.relative_path_from(FOLDER).to_s, it.read.gsub(%r{/\*.*?\*/|"[^"\n]*"}m, "") ] }
  DECLARATIONS = STYLESHEETS.flat_map { |file, css| css.scan(/(?<=[{};])\s*([\w-]+)\s*:(?!:?[\w-]+[^;}]*\{)([^;{}]*)/).map { |property, value| [ file, property, value.squish ] } }
  OUTSIDE_TOKENS = DECLARATIONS.reject { |file, _, _| file == "ui/tokens.css" }

  COLOR = /#|\b(rgba?|hsla?|hwb|lab|lch|oklab|oklch|color|color-mix)\(|(?<![\w-])(white|black|gr[ae]y|silver|red|orange|yellow|green|blue|purple|pink|brown|navy|teal)(?![\w-])/i
  SIZE = /\A(margin|padding|inset|top|right|bottom|left|width|height|min-|max-|inline-size|block-size|flex|grid|--)/i
  LENGTH = /(?![12]px)[\d.]+(px|rem|em|pt|ch|ex|lh|rlh)\b/i # A line of 1px or 2px is a drawing, not a size.

  test "every block is closed and every declaration ends" do
    assert_empty STYLESHEETS.reject { |_, css| css.scan(/[{(]/).size == css.scan(/[})]/).size }.keys, "add the missing brace or parenthesis"
    assert_empty DECLARATIONS.select { |_, _, value| value.match?(/[:"]/) }, "add the missing semicolon or quote"
  end

  test "a color comes from tokens.css" do
    assert_empty OUTSIDE_TOKENS.select { |_, _, value| value.match?(COLOR) }, "use a --color-* of tokens.css"
  end

  test "a size comes from tokens.css, but for a line of 1px or 2px" do
    assert_empty OUTSIDE_TOKENS.select { |_, property, value| property.match?(SIZE) && value.match?(LENGTH) }, "use a --space-* of tokens.css, or an --inset-* beside a border"
  end

  test "text takes its size and its line height from tokens.css" do
    assert_empty OUTSIDE_TOKENS.select { |_, property, value| property == "font-size" && !value.match?(/\Avar\(--text-[\w-]+\)\z/) }, "use a --text-* of tokens.css"
    assert_empty OUTSIDE_TOKENS.select { |_, property, value| property == "line-height" && !value.match?(/\Avar\(--line-[\w-]+\)\z/) }, "use a --line-* of tokens.css"
    assert_empty OUTSIDE_TOKENS.select { |_, property, value| property == "font" && value != "inherit" }, "use font-size and line-height"
  end

  test "a gap has the name of what it stands between" do
    assert_empty OUTSIDE_TOKENS.select { |_, property, value| property.end_with?("gap") && !value.split.all?(/\A(0|var\(--gap-[\w-]+\))\z/) }, "use a --gap-* of tokens.css"
  end
end
