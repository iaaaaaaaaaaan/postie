# The steps of a flow on the page of a connection, with their fields and menus. Everything there is small.
module FlowsHelper
  SEPARATORS = { "new line" => "\n", "comma" => ", ", "space" => " ", "nothing" => "" }

  # A step or a case. One that the selected event does not come to steps back. One that a person added comes into view.
  def flow_node(kind, reached:, added: false, takes_field: false, **options)
    data = { controller: [ ("reveal" if added), ("field-drop" if takes_field) ].compact.join(" ").presence }
    data[:action] = "dragover->field-drop#over dragleave->field-drop#leave drop->field-drop#drop" if takes_field

    { class: [ "surface flow-node", kind, ("is-idle" if event && !reached) ], data:, **options }
  end

  def add_step_id(place, before)
    "add-#{place.tr(":", "-")}-#{before || "end"}"
  end

  # Which kinds of event come past a filter, with a verb that agrees with them.
  def kinds_past(id)
    kinds = Flow::KindsInWords.new(examples.kinds) { |event| preview.passed?(event, id) }
    words = "#{kinds} #{kinds.one? ? "passes" : "pass"}"
    kinds.none? ? ui_warning(words) : words
  end

  def kinds_taken_by(route_id, case_id)
    "takes #{Flow::KindsInWords.new(examples.kinds) { |event| preview.took?(route_id, case_id, event) }}"
  end

  def small_text_field(name, value, label: nil, look: nil, **options)
    look = [ "input input-sm", look ].compact.join(" ")
    text_field_tag name, value, class: look, autocomplete: "off", spellcheck: false, aria: { label: }, **options
  end

  def small_select(name, options, label: nil, **attributes)
    select = select_tag(name, options, class: "input input-sm", aria: { label: }, **attributes)
    tag.span select + ui_icon(:chevron_down), class: "select"
  end

  # Without the tooltip of ui_icon_button, since many of them stand near each other.
  def small_icon_button(icon, label, look: "button-ghost", **options)
    look = "button button-icon button-sm #{look}"
    tag.button ui_icon(icon), type: "button", class: look, title: label, aria: { label: }, **options
  end

  def delete_button_for(thing, address)
    small_icon_button :close, "Delete this #{thing}", **sends_draft(address, method: :delete)
  end

  # For a button that opens the one menu that postie draws then.
  def opens_menu(address)
    { data: { action: "popover#open", popover_url_param: address }, aria: { haspopup: "dialog" } }
  end

  # A title in bold has a hint in a second line.
  def menu_row(words, hint = nil, **options)
    content = hint ? tag.span(safe_join([ tag.strong(words), tag.br, tag.span(hint, class: "note") ])) : words
    tag.button content, class: "menu-item", type: "button", **options
  end

  # A row with what comes of it at its end.
  def menu_choice(words, result, **options)
    menu_row safe_join([ words, result ].compact), **options
  end

  # Around a text, for what an answer changes also while a person writes in it.
  def text_box_data(name:, step:, list:)
    {
      controller: "pill-text",
      pill_text_name_value: name,
      pills_address_param: draft_address(:pills, :show, step:, list:, place: list ? "item" : "text", event_id: event),
      action: <<~ACTIONS.squish
        formdata@document->pill-text#write selectionchange@document->pill-text#follow input->pill-text#stay
        turbo:before-stream-render@document->pill-text#meetAnswer
        click->pills#open keydown.enter->pills#open keydown.space->pills#open
      ACTIONS
    }
  end

  def text_data(placeholder:)
    {
      placeholder:,
      pill_text_target: "text",
      action: <<~ACTIONS.squish
        beforeinput->pill-text#keepPlain input->pill-text#change
        copy->pill-text#copy cut->pill-text#copy paste->pill-text#paste
        mousedown->pill-text#enter focusin->pill-text#arrive
        dragstart->pill-text#follow:prevent drop->pill-text#drop
        compositionstart->pill-text#beginComposing compositionend->pill-text#endComposing
        keydown->pill-text#leavePill keydown->pill-text#pickWithSlash
      ACTIONS
    }
  end
end
