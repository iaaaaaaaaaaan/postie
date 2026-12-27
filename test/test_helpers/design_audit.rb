require "axe/configuration"

module DesignAudit
  extend ActiveSupport::Concern

  included do
    teardown { stop_emulating }
  end

  RENDERED_AUDIT = File.read(File.expand_path("rendered_audit.js", __dir__))

  AXE_OPTIONS = {
    runOnly: { type: "tag", values: %w[ wcag2a wcag2aa wcag21a wcag21aa wcag22aa ] },
    rules: { "target-size": { enabled: true } },
    checks: {
      # axe replaces a check's options instead of merging them, so this lists all of them.
      # It differs from axe's defaults in contrastRatio.large and in ignoreLength, which is false by default and leaves one-character text unchecked.
      "color-contrast": {
        options: {
          ignoreUnicode: true, ignoreLength: true, ignorePseudo: false,
          boldValue: 700, boldTextPt: 14, largeTextPt: 18,
          contrastRatio: { normal: { expected: 4.5 }, large: { expected: 4.5 } },
          pseudoSizeThreshold: 0.25, shadowOutlineEmMax: 0.2, textStrokeEmMin: 0.03
        }
      }
    }
  }

  AXE_AUDIT = <<~JS
    const [ context, options, done ] = arguments

    // axe cannot tell that a menu or a dialog covers the page, and mixes the page into its background. Nor can it tell
    // that a person scrolls what is under the navigation of a phone, or that a space at the end of a line of a message
    // hangs out of the box unseen. It looks for the text of a menu in the region that scrolls around its button, and fails.
    const cover = new CSSStyleSheet()
    cover.replaceSync(".output-message-body { white-space: pre-line }" + (context === "html"
      ? ".shell-nav { position: static }"
      : `body * { visibility: hidden } ${context}, ${context} * { visibility: visible } :has(${context}) { overflow: visible }`))
    document.adoptedStyleSheets = [ cover ]

    const nodes = (rules, ids) => rules
      .filter(rule => !ids || ids.includes(rule.id))
      .flatMap(rule => rule.nodes.map(node => `${rule.id} ${node.target.join(" ")} ${[ ...node.any, ...node.all, ...node.none ].map(check => check.message).join(" ")}`))

    // axe cannot read the background of text that the edge of a scroll region cuts, so it reads that text again in view.
    const unread = async (results) => {
      const still = []
      for (const { target } of results.incomplete.filter(rule => rule.id === "color-contrast").flatMap(rule => rule.nodes)) {
        document.querySelector(target[0]).scrollIntoView({ block: "center" })
        const { violations, incomplete } = await axe.run(target[0], { ...options, runOnly: [ "color-contrast" ] })
        still.push(...nodes([ ...violations, ...incomplete ], [ "color-contrast" ]))
      }
      return still
    }

    axe.run(context, options).then(async (results) => done({
      failures: [ ...nodes(results.violations), ...await unread(results) ],
      checked: {
        "axe color-contrast": nodes(results.passes, [ "color-contrast" ]).length,
        "axe target-size": nodes(results.passes, [ "target-size" ]).length
      }
    })).catch(error => done({ failures: [ `axe: ${error}` ], checked: {} })).finally(() => document.adoptedStyleSheets = [])
  JS

  def emulate(scheme:, width:, touch:, javascript: true)
    @emulated = { scheme:, width:, touch:, javascript: }

    cdp "Emulation.setEmulatedMedia", features: [
      { name: "prefers-color-scheme", value: scheme },
      { name: "prefers-reduced-motion", value: "reduce" }
    ]
    cdp "Emulation.setScrollbarsHidden", hidden: true # first, because a page that is laid out keeps the room of its scroll bars
    cdp "Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1, mobile: touch
    cdp "Emulation.setTouchEmulationEnabled", enabled: touch
    cdp "Emulation.setScriptExecutionDisabled", value: !javascript
  end

  def stop_emulating
    cdp "Emulation.setEmulatedMedia", features: []
    cdp "Emulation.setScrollbarsHidden", hidden: false
    cdp "Emulation.clearDeviceMetricsOverride"
    cdp "Emulation.setTouchEmulationEnabled", enabled: false
    cdp "Emulation.setScriptExecutionDisabled", value: false
  end

  # Audits an open screen in both themes, by touch and by mouse, at the width that the test emulates, and leaves it as it was.
  # The tests walk to their screens by touch, because most other tests walk by mouse.
  def assert_design(label, within: "html")
    opened = @emulated
    execute_script Axe::Configuration.instance.jslib unless evaluate_script("'axe' in window")

    [ true, false ].product(%w[ light dark ]).each do |touch, scheme|
      emulate(**opened, scheme:, touch:)
      look = "#{label}, in #{scheme} by #{touch ? "touch" : "mouse"}"
      [ "(width: #{opened[:width]}px)", "(prefers-color-scheme: #{scheme})", "#{"not " unless touch}(pointer: coarse)" ].each do |query|
        assert evaluate_script("matchMedia(arguments[0]).matches", query), "#{look}: #{query} does not match"
      end

      # Capybara gives a script no more time than it waits for an element, and axe needs more for a long page on a slow machine.
      audits = [ rendered_audit, using_wait_time(30) { evaluate_async_script(AXE_AUDIT, within, AXE_OPTIONS) } ]

      audits.each do |result|
        assert_empty result["failures"], look
        result["checked"].each { |name, count| assert_operator count, :>, 0, "#{look} found no #{name} to check" }
      end
    end

    emulate(**opened)
  end

  def rendered_audit = evaluate_script(RENDERED_AUDIT, UiHelper::STATUSES.values.pluck(:label).uniq)

  private
    def cdp(command, **parameters)
      page.driver.browser.execute_cdp(command, **parameters)
    end
end
