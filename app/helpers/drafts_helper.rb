module DraftsHelper
  STYLES = { "code" => :code, "strike" => :s, "italic" => :em, "bold" => :strong } # and the elements for them
  PANES = { "input" => "Input", "flow" => "Transform", "output" => "Output" }

  # Where postie answers about the draft, or changes it. Until the draft of a new connection has its source and its
  # destination, the address says them.
  def draft_address(name, action, **params)
    controller = name == :draft ? "/connections/drafts" : "/connections/drafts/#{name}"
    connection_id = draft.connection || DraftScoped::NEW
    ends = { source_id: draft.source, destination_id: draft.destination } if !draft.connection && draft.changed?

    url_for controller:, action:, connection_id:, only_path: true, **ends.to_h, **params
  end

  # What a person starts from.
  def saved_in_words(connection)
    person = connection.versions.first&.user
    safe_join([ "Saved ", time_of_save(connection), (" by #{person.name}" if person), "." ].compact)
  end

  # A connection can be older than the first version that postie kept.
  def time_of_save(connection)
    time_since connection.versions.first&.created_at || connection.created_at
  end

  def time_since(time)
    shown_time(time) { "#{time_ago_in_words time} ago" }
  end

  # For a button that sends all that stands on the page, and does one thing more.
  def sends_draft(address, method: :post)
    { type: "submit", form: "draft-form", formaction: address, name: "_method", value: method }
  end

  def saves_draft
    if draft.connection
      sends_draft(connection_path(draft.connection), method: :patch)
    else
      { **sends_draft(connections_path), data: { turbo_action: "replace" } } # or Back would offer to make it again
    end
  end

  def sends_test
    sending = ui_icon(:destinations) + tag.span(ui_meanwhile("Sending…", instead_of: "Send test"))

    {
      **sends_draft(draft_address(:tests, :create)),
      title: "Sends the selected event for real, through the transform as it is here",
      disabled: event.nil? || draft.destination.nil?,
      data: { turbo_submits_with: sending, shows_tab: "editor-tab-output", patient: true }
    }
  end

  def draft_form_data
    {
      controller: "autosave own-field popover pills",
      action: <<~ACTIONS.squish
        input->autosave#later change->autosave#later change->autosave#now focusout->autosave#now
        turbo:visit@document->autosave#leave pagehide@window->autosave#leave
        submit->autosave#takeTurn turbo:submit-start->autosave#start turbo:submit-end->autosave#end
        turbo:before-fetch-response->autosave#receive
        turbo:frame-missing@document->autosave#giveUp:prevent turbo:fetch-request-error@document->autosave#giveUp
        focusin->own-field#hold focusout->own-field#release input->own-field#change change->own-field#change
        turbo:submit-start->own-field#start turbo:before-morph-attribute->own-field#keepOpen
        formdata@document->pills#write pills:menu->popover#load turbo:submit-end->popover#tellAgain
        beforetoggle->popover#takeFocus:capture
      ACTIONS
    }
  end

  # Than the page showed before this answer.
  def another_event?
    draft_fields["tree"] != event&.id.to_s
  end

  def kind_and_number(event)
    "#{event.topic || event.what || "Webhook"} ##{event.id}"
  end

  # A mark for each outcome that the flow has for these events.
  def marks_of(events)
    marks = {
      "send" => ui_mark(:sends, "Sends"),
      "skip" => ui_mark(:skipped, "Skips"),
      "error" => ui_mark(:failed, "Fails")
    }
    statuses = events.map { |event| preview.status_of(event) }
    tag.span safe_join(marks.values_at(*marks.keys & statuses)), class: "editor-marks"
  end

  def too_large_to_show(topics)
    names = topics.map { |topic| topic || "event without a kind" }
    one, all = [ Draft::Examples::LARGEST, Draft::Examples::TOGETHER ].map { |size| number_to_human_size(size) }

    "The newest #{few_names(names)} #{names.one? ? "is" : "are"} too large to show. " \
      "The editor has room for events of up to #{one}, and for #{all} in all."
  end

  # The calls such as @here that a person typed in the message of this event, where they are only words.
  def typed_calls
    step = draft.flow.find(preview.stopped_at)
    draft.flow.text_of(step).typed_calls(draft.flow.destination.mentions.names)
  end

  # A text such as "[main] Deployed" only starts like a list.
  LIKE_JSON = /\A\s*(\{\s*"|\[\s*[\[{"]|\{.*\}\s*\z)/m

  def looks_like_broken_json?(request)
    is_text = request[:request_headers]["content-type"].start_with?("text/plain")
    is_text && request[:request_body].match?(LIKE_JSON)
  end

  def unknown_mentions_in_words
    names = draft.left_out
    return if names.empty?

    "#{draft.destination.title} has no #{names.join(" and no ")}, so the message goes without. " \
      "Choose the destination from before, and it is there again."
  end

  # A message as its reader sees it. The text of a webhook is never markup here.
  def message_piece(piece)
    case piece["t"]
    when "link" then link_to(piece["text"], piece["href"], target: "_blank", rel: "noopener noreferrer nofollow")
    when "mention" then tag.span(piece["text"], class: "output-mention")
    when "date" then clock(Time.at(piece["at"]).utc)
    else styled_piece(piece)
    end
  end

  def readable_json(value)
    value = JSON.parse(value) if value.is_a?(String)
    JSON.pretty_generate(value).truncate(50_000, omission: "\n…")
  rescue JSON::ParserError
    value
  end

  private
    def styled_piece(piece)
      elements = STYLES.select { |style, _| piece[style] }.values
      elements.reduce(ERB::Util.html_escape(piece["text"])) { |inner, element| content_tag(element, inner) }
    end
end
