module WatchesHelper
  def sign_in_field(form, field)
    options = { spellcheck: "false", data: { action: "preview#clear" } }

    if field.in?(Watch::SignIn::SECRETS.values.flatten)
      form.password_field field, **options, **secret_options(form.object, field, hint: (SavedSecrets::HIDDEN_USER if field == "user")), autocomplete: "new-password"
    else
      form.text_field field, **options, required: true, autocomplete: "off"
    end
  end

  # What the field of each secret says after a look, by its id.
  def secret_placeholders(watch)
    Watch::SignIn::SECRETS.values.flatten.to_h { [ field_id(:watch, it), secret_options(watch, it)[:placeholder].to_s ] }
  end

  def watch_status(watch)
    if watch.failing? then :unreadable
    elsif watch.looked_at then :works
    else :not_checked
    end
  end

  def look_title(look)
    look.status ? [ look.status, Rack::Utils::HTTP_STATUS_CODES[look.status] ].compact.join(" ") : "No answer"
  end

  def next_look_in_words(watch)
    "postie checks the URL again #{watch.next_look_at.past? ? "now" : "in #{span watch.next_look_at - Time.current}"}."
  end

  # After failures, or because the other side asked for it.
  def waits_longer?(watch, last_look)
    watch.failing? && watch.next_look_at - last_look.created_at > watch.every.minutes + 1.minute
  end

  # How often postie checks, when it did, and when it does again.
  def checks_in_words(watch, last_look)
    often = "postie checks it every #{minutes watch.every}#{" while it works" if waits_longer?(watch, last_look)}"
    going = watch.next_look_at.past? ? "now" : shown_time(watch.next_look_at) { "in #{span watch.next_look_at - Time.current}" }
    return safe_join([ often, ", the first time ", going, "." ]) unless last_look

    safe_join [ often, ", the last time ", time_ago(last_look.created_at), " and next ", going, "." ]
  end

  # What a check found. The page says the reason of the last failure in full already.
  def look_in_words(look, last_look)
    look.passed? || look.status == 200 || look.note != last_look.note ? look.note : look_title(look)
  end

  def minutes(number)
    pluralize number_with_delimiter(number), "minute"
  end

  def item_title(item)
    Source::Kind::WATCHED.event_name(Webhook.new(body: item.body)) || "Item #{item.id.truncate(255)}"
  end

  # Asks for the preview, and saves nothing.
  def look_button(watch, label, **)
    ui_button label, type: "submit", formaction: watch.persisted? ? watch_preview_path(watch) : watches_preview_path, data: { turbo_frame: "preview", turbo_submits_with: "Looking…" }, **
  end

  def save_button(watch, anyway: false)
    label = watch.persisted? ? "Save" : "Watch it"

    ui_button anyway ? "#{label} anyway" : label, type: "submit", variant: anyway ? :secondary : :primary, data: { turbo_frame: "_top" }
  end

  def what_comes_next(preview)
    if preview.fresh.nil?
      "When you save, postie only notes what is there at that moment. Each item that comes after that is an event."
    elsif preview.fresh.empty?
      "It knows all of them already."
    else
      "#{number_with_delimiter preview.fresh.size} of them #{preview.fresh.one? ? "is" : "are"} new, and an event with the next check."
    end
  end
end
