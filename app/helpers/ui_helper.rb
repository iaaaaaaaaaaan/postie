module UiHelper
  ICONS = {
    alert: "M8 2.5 14.5 13.5h-13ZM8 6.5v3M8 11.5v.01",
    arrow_down: "M8 3v10M4 9l4 4 4-4",
    arrow_right: "M2 8h12M10.5 4.5 14 8l-3.5 3.5",
    arrow_up: "M8 13V3M4 7l4-4 4 4",
    check: "m3 8.5 3.5 3.5L13 4.5",
    check_circle: "M14 8A6 6 0 1 1 2 8a6 6 0 0 1 12 0ZM5.5 8.2l1.8 1.8 3.2-3.6",
    chevron_down: "m4 6 4 4 4-4",
    chevron_left: "m10 4-4 4 4 4",
    chevron_right: "m6 4 4 4-4 4",
    clock: "M14 8A6 6 0 1 1 2 8a6 6 0 0 1 12 0ZM8 4.5V8l2.5 1.5",
    close: "m4 4 8 8M12 4l-8 8",
    connections: "M6 8a2 2 0 1 1-4 0 2 2 0 0 1 4 0ZM14 8a2 2 0 1 1-4 0 2 2 0 0 1 4 0ZM6 8h4",
    copy: "M6 6h7.5v7.5H6ZM4 10H2.5V2.5H10V4",
    deliveries: "m8 2 5.5 3v6L8 14l-5.5-3V5ZM2.5 5 8 8l5.5-3M8 8v6",
    destinations: "M14 2 7.5 8.5M14 2 9.5 14l-2-5.5L2 6.5Z",
    download: "M8 2.5v7.5M4.5 7 8 10.5 11.5 7M3 13.5h10",
    events: "M2 9h3.5l1 2h3l1-2H14M2 9l2-6h8l2 6v4H2Z",
    filter: "M2.5 3h11L9 8.5V13l-2-1V8.5Z",
    grid: "M3 3h4v4H3ZM9 3h4v4H9ZM3 9h4v4H3ZM9 9h4v4H9Z",
    info: "M14 8A6 6 0 1 1 2 8a6 6 0 0 1 12 0ZM8 7.5V11M8 5v.01",
    menu: "M2.5 4h11M2.5 8h11M2.5 12h11",
    minus_circle: "M14 8A6 6 0 1 1 2 8a6 6 0 0 1 12 0ZM5.5 8h5",
    more: "M4.25 8a.75.75 0 1 1-1.5 0 .75.75 0 0 1 1.5 0ZM8.75 8a.75.75 0 1 1-1.5 0 .75.75 0 0 1 1.5 0ZM13.25 8a.75.75 0 1 1-1.5 0 .75.75 0 0 1 1.5 0Z",
    pause: "M5.5 3v10M10.5 3v10",
    play: "M4.5 2.5 13 8l-8.5 5.5Z",
    person: "M10.8 5.5a2.8 2.8 0 1 1-5.6 0 2.8 2.8 0 0 1 5.6 0ZM2.5 14c0-3 2.5-5 5.5-5s5.5 2 5.5 5",
    plus: "M8 3v10M3 8h10",
    refresh: "M13 8a5 5 0 1 1-1.5-3.5M13.5 2v3h-3",
    route: "M4 2.5v11M4 10c0-3 2-4.5 5-4.5h4M11 3.5l2 2-2 2",
    search: "M11 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0ZM10 10l3.5 3.5",
    sign_out: "M6.5 2.5H3v11h3.5M6.5 8H14M10.5 4.5 14 8l-3.5 3.5",
    sources: "M2.5 8H10M6.5 4.5 10 8l-3.5 3.5M9 2.5h4.5v11H9",
    users: "M8.5 5.5a2.5 2.5 0 1 1-5 0 2.5 2.5 0 0 1 5 0ZM1.5 13.5a4.5 4.5 0 0 1 9 0M10.5 3.2a2.5 2.5 0 0 1 0 4.6M12 9.4a4.5 4.5 0 0 1 2.5 4.1",
    wire: "M6 4h8M6 8h8M6 12h8M2.5 4v.01M2.5 8v.01M2.5 12v.01",
    x_circle: "M14 8A6 6 0 1 1 2 8a6 6 0 0 1 12 0ZM6 6l4 4M10 6l-4 4"
  }.freeze

  BUTTON_VARIANTS = {
    primary: "button-primary",
    secondary: "button-secondary",
    ghost: "button-ghost",
    danger: "button-danger"
  }.freeze

  # A button is md. In the header of a box and in the editor it is sm.
  BUTTON_SIZES = { sm: "button-sm", md: "button-md" }.freeze

  # Before the words of a button: to make, to copy, to download and to send for real at once. A state has none of these, so
  # a person tells what to press from what is.
  BUTTON_ICONS = %i[ plus copy download destinations ].freeze

  # What everybody knows without a word.
  ICON_BUTTON_ICONS = %i[ close plus more copy download ].freeze
  ICON_BUTTON_VARIANTS = BUTTON_VARIANTS.slice(:ghost, :secondary).freeze

  ALIGNMENTS = { start: "align-start", center: "align-center", end: "align-end" }.freeze

  SORT_ICONS = { ascending: :arrow_up, descending: :arrow_down }.freeze

  TONES = {
    neutral: { class: "tone-neutral", icon: :minus_circle },
    info: { class: "tone-info", icon: :info },
    success: { class: "tone-success", icon: :check_circle },
    warning: { class: "tone-warning", icon: :alert },
    danger: { class: "tone-danger", icon: :x_circle }
  }.freeze

  # How many names a sentence has at most.
  NAMED = 3

  # Every state that postie shows. What is broken is loud, and what waits for a person or for another try is soft. All else
  # went well, waits its turn or is simply so, and is calm: an icon with words that step back.
  STATUSES = {
    failed: { label: "Failed", look: :loud, tone: :danger, icon: :x_circle },
    failing: { label: "Failing", look: :loud, tone: :danger, icon: :x_circle },
    fails: { label: "Fails", look: :loud, tone: :danger, icon: :x_circle },
    unreadable: { label: "Cannot read it", look: :loud, tone: :danger, icon: :x_circle },

    retrying: { label: "Retrying", look: :soft, tone: :warning, icon: :refresh },
    down: { label: "Retrying", look: :soft, tone: :warning, icon: :refresh },
    paused: { label: "Paused", look: :soft, tone: :info, icon: :pause },
    field_gone: { label: "Field gone", look: :soft, tone: :warning, icon: :alert },
    refused: { label: "Refused", look: :soft, tone: :warning, icon: :alert },
    needs_secret: { label: "Needs a secret", look: :soft, tone: :warning, icon: :alert },
    still_used: { label: "Still used", look: :soft, tone: :warning, icon: :clock },
    locked_out: { label: "Cannot sign in", look: :soft, tone: :warning, icon: :alert },
    going: { label: "Goes soon", look: :soft, tone: :warning, icon: :clock },

    delivered: { label: "Delivered", look: :calm, tone: :success, icon: :check_circle },
    sends: { label: "Sends this event", look: :calm, tone: :success, icon: :check_circle },
    healthy: { label: "Healthy", look: :calm, tone: :success, icon: :check_circle },
    works: { label: "Works", look: :calm, tone: :success, icon: :check_circle },
    worked: { label: "Worked", look: :calm, tone: :success, icon: :check_circle },
    passes: { label: "Passes", look: :calm, tone: :success, icon: :check_circle },
    passed: { label: "Passed", look: :calm, tone: :success, icon: :check_circle },
    signature_checked: { label: "Signature checked", look: :calm, tone: :success, icon: :check_circle },
    on: { label: "On", look: :calm, tone: :success, icon: :check_circle },
    active: { label: "Active", look: :calm, tone: :success, icon: :check_circle },
    saved: { label: "Saved", look: :calm, tone: :success, icon: :check_circle },

    queued: { label: "Queued", look: :calm, tone: :info, icon: :clock },
    on_its_way: { label: "On its way", look: :calm, tone: :info, icon: :clock },
    throttled: { label: "Waiting", look: :calm, tone: :info, icon: :clock },
    in_line: { label: "Waiting", look: :calm, tone: :info, icon: :clock },
    confirming: { label: "Waits", look: :calm, tone: :info, icon: :clock },
    not_checked: { label: "Not checked yet", look: :calm, tone: :info, icon: :clock },
    catching_up: { label: "Catching up", look: :calm, tone: :info, icon: :refresh },

    skipped: { label: "Skipped", look: :calm, tone: :neutral, icon: :minus_circle },
    repeat: { label: "Repeat", look: :calm, tone: :neutral, icon: :minus_circle },
    not_connected: { label: "Not connected", look: :calm, tone: :neutral, icon: :minus_circle },
    before_connection: { label: "Arrived before its connection", look: :calm, tone: :neutral, icon: :minus_circle },
    connection_deleted: { label: "Connection deleted", look: :calm, tone: :neutral, icon: :minus_circle },
    off: { label: "Off", look: :calm, tone: :neutral, icon: :minus_circle },
    dismissed: { label: "Not needed", look: :calm, tone: :neutral, icon: :check },
    undone: { label: "Undone", look: :calm, tone: :neutral, icon: :minus_circle },
    quiet: { label: "Quiet", look: :calm, tone: :neutral, icon: :clock },
    owner: { label: "Owner", look: :calm, tone: :neutral, icon: :person },
    no_password: { label: "No password", look: :calm, tone: :neutral, icon: :info },
    deactivated: { label: "Deactivated", look: :calm, tone: :neutral, icon: :minus_circle },
    in_draft: { label: "In the draft", look: :calm, tone: :neutral, icon: :info },
    issue_open: { label: "Open", look: :calm, tone: :info, icon: :clock },
    issue_closed: { label: "Closed", look: :calm, tone: :neutral, icon: :check }
  }.freeze

  def ui_icon(name, label: nil)
    accessibility = label ? { role: "img", aria: { label: } } : { aria: { hidden: true } }

    tag.svg(tag.path(d: ICONS.fetch(name)), class: "icon", viewBox: "0 0 16 16", width: 16, height: 16, **accessibility)
  end

  # The gallery says when to use which variant.
  def ui_button(label, icon: nil, variant: :secondary, size: :md, **attrs)
    ui_pressable safe_join([ (icon_among(BUTTON_ICONS, icon) if icon), tag.span(label) ].compact), **attrs,
      class: token_list("button", BUTTON_VARIANTS.fetch(variant), BUTTON_SIZES.fetch(size), attrs[:class])
  end

  # Words for while something runs, such as those of a button that started it. Those from before keep their room, so that nothing
  # beside it moves under a second press.
  def ui_meanwhile(words, instead_of:)
    tag.span safe_join([ tag.span(words), tag.span(instead_of, aria: { hidden: true }) ]), class: "meanwhile"
  end

  def ui_icon_button(icon, label, variant: :ghost, size: :md, **attrs)
    button = ui_pressable icon_among(ICON_BUTTON_ICONS, icon), **attrs, aria: { label:, **attrs.fetch(:aria, {}) },
      class: token_list("button", "button-icon", ICON_BUTTON_VARIANTS.fetch(variant), BUTTON_SIZES.fetch(size), attrs[:class])
    render("ui/tooltip", text: label) { button }
  end

  # What a row of a menu does in the page. The menu closes first, so a dialog gives the focus back to its button.
  def menu_action(action, in_menu: true)
    in_menu ? "menu#closeAndRestoreFocus #{action}" : action
  end

  # The panes of one page. A person sees the one whose tab they press.
  def ui_tablist(name, **attrs, &)
    tag.div role: "tablist", aria: { label: name }, **attrs, class: token_list("tabs", "tabs-sm", attrs[:class]), &
  end

  def ui_tab(label, **attrs)
    tag.button label, type: "button", role: "tab", class: "tab", **attrs
  end

  # The box of a menu that a script fills and opens. ui/menu is one that a button of the page opens.
  def ui_popover(name, **attrs)
    tag.div popover: "auto", role: "dialog", aria: { label: name }, **attrs, class: token_list("surface", "menu-panel", "menu-sm", attrs[:class])
  end

  # A button, a link, or a form with a button, by what a press does.
  def ui_pressable(content, href: nil, method: nil, **attrs)
    if href.nil?
      tag.button(content, type: "button", **attrs)
    elsif method.nil? || method.to_sym == :get
      link_to(content, href, attrs)
    else
      button_to(href, method:, form_class: "button-form", **attrs) { content }
    end
  end

  # The way back is a link, because it changes nothing.
  def ui_back(label, href:, **attrs)
    link_to safe_join([ ui_icon(:chevron_left), tag.span(label) ]), href, class: "link link-back", **attrs
  end

  # Such as "#ops, #eng, #data, and 2 more".
  def few_names(names)
    more = names.size - NAMED

    [ *names.first(NAMED), *("#{more} more" if more.positive?) ].to_sentence
  end

  # A state looks the same wherever it stands. Its words can say more than its label, such as "Failing · 2 failed".
  def ui_status(name, words = nil)
    STATUSES.fetch(name.to_sym) => { label:, look:, tone:, icon: }
    tag.span safe_join([ ui_icon(icon), words || label ]), class: [ "badge", "badge-#{look}", TONES.dig(tone, :class) ]
  end

  # What a person should know before they press, in a line of its own.
  def ui_warning(words)
    tag.span safe_join([ ui_icon(:alert), tag.span(words) ]), class: "warning tone-warning"
  end

  # The same where there is only room for its icon, which has the words as its name.
  def ui_mark(name, words = nil)
    STATUSES.fetch(name.to_sym) => { label:, tone:, icon: }
    tag.span ui_icon(icon, label: words || label), class: [ "mark", TONES.dig(tone, :class) ]
  end

  # A filter with its field, and not a link, which would carry the other filters as they were when the page was made.
  def ui_chip(label, field, count: nil, icon: nil)
    tag.label safe_join([ field, (ui_icon(icon) if icon), tag.span(label), (tag.span(count, class: "chip-count") if count) ].compact, " "), class: "chip"
  end

  # What something is and not how it does, so it never changes, such as the kind that a message was made for.
  def ui_tag(words)
    tag.span words, class: "tag"
  end

  def ui_chart_ceiling(maximum)
    (0..).lazy.flat_map { |power| [ 2, 4, 10 ].map { |step| step * 10**power } }.find { |ceiling| ceiling >= maximum }
  end

  private
    def icon_among(names, name)
      names.include?(name) ? ui_icon(name) : raise(ArgumentError, "the icon #{name} is not one of #{names.to_sentence}")
    end
end
