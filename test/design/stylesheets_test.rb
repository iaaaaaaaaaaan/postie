require "test_helper"
require "test_helpers/stylesheet"

class StylesheetsTest < ActiveSupport::TestCase
  STYLESHEETS = Stylesheet.all
  DECLARATIONS = STYLESHEETS.flat_map(&:declarations).reject { it.file == "ui/tokens.css" }

  COLOR = /#|\b(rgba?|hsla?|hwb|lab|lch|oklab|oklch|color|color-mix)\(|(?<![\w-])(white|black|gr[ae]y|silver|red|orange|yellow|green|blue|purple|pink|brown|navy|teal)(?![\w-])/i

  SIZE = /\A(margin|padding|inset|top|right|bottom|left|width|height|min-|max-|inline-size|block-size|flex|grid|--)/i
  LENGTH = /(?![12]px)[\d.]+(px|rem|em|pt|ch|ex|lh|rlh)\b/i # A line of 1px or 2px is a drawing, not a size.

  LOOK = /\A(color|background(-color|-image)?|border(-[a-z-]+)?|box-shadow|font(-size|-weight|-family)?|text-transform|letter-spacing)\z/
  NO_LOOK = /\A(0|none|inherit|transparent)\z/

  # How often the stylesheet of a page still decides how something looks. A number only falls.
  LOOKS_OF_PAGES = { "changes.css" => 4, "editor.css" => 82, "gallery.css" => 2, "signed_out.css" => 1, "wire.css" => 36 }

  # A page is made of the classes in these: rows, words, boxes, fields, and how they stand. All others in ui/ belong to a component.
  FOR_PAGES = %w[ actions base form link list stack surface text tone ].map { "ui/#{it}.css" }
  FOR_CELLS = %w[ log-clip ] # A page puts it on what it gives to a row of the log table.

  # The components, the gallery, the frame of every page, and the script that makes the components of the editor.
  DRAWN_IN = %r{\Aapp/(views/(ui|components|layouts)/|helpers/ui_helper\.rb|javascript/editor/dom\.js)}
  WRITTEN = /class(?:Name)?(?:=|: | = )("(?!<%)[^"]*"|`[^`]*`|\[[^\]]*\])|(?:token_list|classList\.\w+)[ (]([^)]*)/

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

  test "the stylesheet of a page says where things stand, and leaves their look to ui/" do
    looks = DECLARATIONS.reject { it.file.start_with?("ui/") }.select { it.property.match?(LOOK) && !it.value.match?(NO_LOOK) }

    assert_equal LOOKS_OF_PAGES, looks.group_by(&:file).transform_values(&:size), "give a new look to ui/, and lower the number of one that went"
  end

  test "a class of a component is written by the component alone" do
    owned = STYLESHEETS.select { it.file.start_with?("ui/") && !it.file.in?(FOR_PAGES) }.flat_map(&:classes) - STYLESHEETS.select { it.file.in?(FOR_PAGES) }.flat_map(&:classes) - FOR_CELLS
    pages = Rails.root.glob("app/{views,helpers,javascript}/**/*.{erb,rb,js}").index_by { it.relative_path_from(Rails.root).to_s }.reject { |name, _| name.match?(DRAWN_IN) }

    by_hand = pages.flat_map do |name, file|
      file.each_line.with_index(1).flat_map { |text, line| text.scan(WRITTEN).join(" ").scan(/[a-z][\w-]*/).intersection(owned).map { ".#{it} in #{name}:#{line}" } }
    end

    assert_not_empty owned
    assert_empty by_hand, "render the partial of ui/, or call the helper, or in the editor the function of editor/dom.js"
  end
end
