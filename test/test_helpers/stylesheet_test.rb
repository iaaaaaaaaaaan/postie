require "test_helper"
require "test_helpers/stylesheet"

class StylesheetTest < ActiveSupport::TestCase
  test "reads the declarations, whatever a comment, a string or a URL says" do
    stylesheet = Stylesheet.new("note.css", <<~'CSS')
      @layer base, components;
      @import url("data:text/css;base64,e30=") layer(base);

      /* It's red: { top: 0; */
      @media (width >= 768px) and (prefers-color-scheme: dark) {
        .note:hover, .note[title="a: {"] {
          content: "\"}; top: 0"; mask: url(data:image/svg+xml;base64,PHN2Zz4=) center;

          &:not(:first-child)::before { inline-size: calc(100% - 1px) }
          transition: color 1s,
            opacity 1s;
        }
      }
    CSS

    assert_empty stylesheet.syntax_errors
    assert_equal [
      [ 7, "content", "" ],
      [ 7, "mask", "center" ],
      [ 9, "inline-size", "calc(100% - 1px)" ],
      [ 10, "transition", "color 1s, opacity 1s" ]
    ], stylesheet.declarations.map { [ it.line, it.property, it.value ] }
    assert_equal %w[ note ], stylesheet.classes
  end

  test "names the classes that it is about, and not those that it only asks for" do
    stylesheet = Stylesheet.new("row.css", <<~CSS)
      @media (width >= 768px) {
        .row:has(+ .other, > :not(.another)):hover > .row-title, a.row-link {
          top: 0;

          .align-end > & { margin: .5rem; }
        }
      }
    CSS

    assert_equal %w[ row row-title row-link align-end ], stylesheet.classes
  end

  test "says where a semicolon, a brace, a parenthesis or a quote is missing" do
    {
      "a {\n  color: red\n  top: 0;\n}" => "a.css:2 color: red top: 0;",
      "a {\n  color: red\n  &:hover { top: 0; }\n}" => "a.css:2 color: red &:hover {",
      "a {\n  b {\n    top: 0;\n}" => "a.css opens 2 blocks and closes 1",
      "a {\n  top: calc(1px;\n}" => "a.css:2 top: calc(1px;",
      "a {\n  content: \";\n}" => "a.css:2 content: \";",
      "a {\n  top: 0;\n}\n/* b" => "a.css:4 /* b"
    }.each { |css, error| assert_equal [ error ], Stylesheet.new("a.css", css).syntax_errors }
  end
end
