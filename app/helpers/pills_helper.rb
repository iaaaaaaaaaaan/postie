module PillsHelper
  # A text with pills, for a browser to edit. A line break ends each line, so that the last one is open too.
  def message_text(text, step:, list: nil)
    text.parts.each_with_object([]) { |part, html|
      if part["t"] == "text"
        html.concat part["text"].split(/\r?\n/, -1).flat_map { |line| [ tag.br, line ] }.drop(1)
      else
        pill = MessageText::Pill.new(part)
        html << pill_in_text(pill, preview_value(pill, step, list))
      end
    }.push(tag.br).then { |html| safe_join(html) }
  end

  # An element that the browser moves, copies and deletes as one. It shows what the event has or the name of the field,
  # as the person chose for the page.
  def pill_tag(pill, value = nil)
    shown = ShownValue.new(value)
    tone = pill.mention? ? "tone-warning" : tone_of(shown)

    tag.span(
      pill_words(pill, shown),
      class: [ "flow-pill", tone ],
      contenteditable: "false",
      tabindex: 0,
      role: "button",
      title: pill_title(pill, shown),
      data: { part: pill.to_json }
    )
  end

  # Another one than most values have, for one that has more in it, or nothing.
  def tone_of(shown)
    case shown.kind
    when :list, :object
      "tone-warning"
    when :missing
      "tone-neutral"
    end
  end

  # In a rule, only the name of the field.
  def pill_of_rule(pill, id: nil, **data)
    name = pill_name(pill)
    data = { part: pill.to_json, **data }
    tag.button name, type: "button", id:, class: "flow-pill flow-pill-name", title: name, data:
  end

  # The HTML of a pill in an attribute, for a script to put into a text. As a plain string it is escaped there once
  # more.
  def pill_source(pill, value = nil, in_rule: false)
    (in_rule ? pill_of_rule(pill) : pill_tag(pill, value)).to_str
  end

  # What a choice in the menu of a pill does to it.
  def change_of(choice)
    if choice.pill.list?
      { action: "pills#repeat popover#close", pills_each_param: choice.pill.part.except("list") }
    else
      { action: "pills#add", pills_added_param: choice.added, pills_ahead_param: choice.ahead }
    end
  end

  # A setting of a format in the menu of a pill.
  def format_field(format, id, setting, label, **)
    data = format_setting(id, setting)
    small_text_field(nil, format[setting], id: nil, form: "", look: "mono", label:, data:, **)
  end

  def format_setting(id, setting)
    { action: "input->pills#set", pills_format_param: id, pills_setting_param: setting }
  end

  private
    # In an element that can be edited, or a browser would let nobody write between two pills, or before one that begins
    # a line. It has a class, since a browser leaves out an element that says nothing.
    def pill_in_text(pill, value)
      tag.span(pill_tag(pill, value), class: "pill-room")
    end

    def preview_value(pill, step, list)
      preview.value_of(pill, step, list:) unless pill.mention?
    end

    def pill_words(pill, shown)
      return pill.name if pill.mention?

      value = [ shown.words, ("one line each" if pill.list?) ].compact.join(", ")
      value += "\u00a0ƒ" if pill.formats.any?
      tag.span(value, class: "pill-value") + tag.span(pill_name(pill), class: "pill-name")
    end

    def pill_name(pill)
      [ pill.name, *pill.format_names ].join(" · ")
    end

    def pill_title(pill, shown)
      pill.mention? ? pill.name : "#{pill_name(pill)}\n#{shown.words(300)}"
    end
end
