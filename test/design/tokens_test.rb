require "test_helper"
require "test_helpers/stylesheet"

class TokensTest < ActiveSupport::TestCase
  SURFACES = %w[ canvas sunken raised hover selected ]
  TONES = %w[ info success warning danger neutral ]
  TONE_SURFACES = TONES.map { |tone| "#{tone}-bg" }

  PAIRS = [
    [ 7, %w[ text ], SURFACES + TONE_SURFACES ],
    [ 2.2, %w[ text ], %w[ text-muted ] ], # So that a person sees at once which text steps back.
    [ 4.5, %w[ text-muted accent-text danger-text ], SURFACES ],
    [ 4.5, %w[ on-accent ], %w[ accent accent-hover accent-active ] ],
    [ 4.5, %w[ on-danger ], %w[ danger-solid danger-solid-hover ] ],
    [ 4.5, %w[ tooltip-text ], %w[ tooltip-bg ] ],
    *TONES.map { |tone| [ 4.5, [ "#{tone}-text" ], [ "#{tone}-bg" ] ] },

    [ 3, %w[ border-control ], SURFACES ],
    [ 3, %w[ info-text success-text neutral-text ], SURFACES ], # The icon of a state that has no ground of its own.
    [ 3, %w[ focus ], SURFACES + TONE_SURFACES ],
    [ 3, %w[ chart ], %w[ canvas raised ] ],
    *TONES.map { |tone| [ 3, [ "#{tone}-border" ], SURFACES + [ "#{tone}-bg" ] ] }
  ].flat_map { |minimum, foregrounds, backgrounds| foregrounds.product(backgrounds, [ minimum ]) }

  DECORATIVE = %w[ border backdrop ]

  light_css, dark_css = Rails.root.join("app/assets/stylesheets/ui/tokens.css").read.split("@media (prefers-color-scheme: dark)")
  light = light_css.scan(/--color-([\w-]+):\s*([^;]+);/).to_h

  SCHEMES = { "light" => light, "dark" => light.merge(dark_css.scan(/--color-([\w-]+):\s*([^;]+);/).to_h) }

  SCHEMES.each do |scheme, tokens|
    test "#{scheme} color pairs meet their contrast minimum" do
      failures = PAIRS.filter_map do |foreground, background, minimum|
        ratio = contrast(tokens.fetch(foreground), tokens.fetch(background))
        "#{foreground} on #{background} is #{ratio.floor(2)}:1, needs #{minimum}:1" if ratio < minimum
      end

      assert_empty failures, "#{scheme} scheme"
    end
  end

  test "bars beside each other can be told apart without their color" do
    fills = Stylesheet.all.flat_map(&:declarations).select { it.file == "ui/hour_bars.css" && it.property == "fill" }
    colors = fills.filter_map { it.value[/\Avar\(--color-([\w-]+)\)\z/, 1] }

    assert_operator colors.size, :>, 1
    SCHEMES.each do |scheme, tokens|
      assert_empty colors.combination(2).select { |pair| contrast(*tokens.values_at(*pair)) < 2 }, "#{scheme} scheme: take colors further apart, or draw one of them hollow"
    end
  end

  test "neighboring sizes of text can be told apart" do
    sizes = Rails.root.join("app/assets/stylesheets/ui/tokens.css").read.scan(/--text-([\w-]+): (\d+)px;/).to_h.transform_values(&:to_i)
    sizes.delete("code") # Its letters look as large as those of the next size.

    assert_operator sizes.size, :>, 1
    assert_empty sizes.values.sort.each_cons(2).select { |smaller, larger| larger < smaller * 1.125 }, "take them further apart, by at least an eighth"
  end

  test "dark scheme changes the surfaces" do
    SURFACES.each { |surface| assert_not_equal SCHEMES["light"][surface], SCHEMES["dark"][surface], surface }
  end

  test "every color token is in a contrast pair or is listed as decorative" do
    checked = PAIRS.flat_map { |foreground, background, _| [ foreground, background ] } + DECORATIVE

    assert_equal checked.uniq.sort, SCHEMES["dark"].keys.sort
  end

  test "stylesheets use only the custom properties that exist, and all of them" do
    css = Rails.root.glob("app/assets/stylesheets/**/*.css").map(&:read).join
    defined = css.scan(/(--[\w-]+):/).flatten.uniq
    used = css.scan(/var\((--[\w-]+)\)/).flatten.uniq

    assert_empty used - defined, "used but not defined"
    assert_empty defined - used, "defined but not used"
  end

  private
    def contrast(*colors)
      darker, lighter = colors.map { |color| luminance(color) }.sort
      (lighter + 0.05) / (darker + 0.05)
    end

    def luminance(color)
      channels = color[/\A#(\h{6})\z/, 1].scan(/../).map do |hex|
        value = hex.to_i(16) / 255.0
        value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055)**2.4
      end

      channels.zip([ 0.2126, 0.7152, 0.0722 ]).sum { |value, weight| value * weight }
    end
end
