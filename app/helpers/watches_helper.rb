module WatchesHelper
  def sign_in_field(form, field)
    options = { required: true, autocomplete: "off", spellcheck: "false", data: { action: "preview#clear" } }
    return form.text_field field, **options unless field.in?(Watch::SignIn::SECRETS.values.flatten)

    saved = form.object.saved?(field)
    form.password_field field, **options, value: nil, autocomplete: "new-password", required: !saved, placeholder: (DestinationsHelper::SAVED if saved)
  end

  def watch_badge(watch)
    if watch.failing?
      ui_badge "Cannot read it", tone: :danger, icon: :x_circle
    elsif watch.looked_at
      ui_badge "Works", tone: :success, icon: :check_circle
    else
      ui_badge "Not checked yet", tone: :neutral, icon: :clock
    end
  end

  def look_title(look)
    look.status ? [ look.status, Rack::Utils::HTTP_STATUS_CODES[look.status] ].compact.join(" ") : "No answer"
  end

  def next_look(watch)
    watch.next_look_at.past? ? "Now" : time_tag(watch.next_look_at, watch.next_look_at.to_fs(:db))
  end

  def minutes(number)
    pluralize number_with_delimiter(number), "minute"
  end

  def item_title(item)
    Source::Kind::WATCHED.event_name(Webhook.new(body: item.body)) || "Item #{item.id.truncate(255)}"
  end

  # Both buttons are in a form that saves. This one only asks for the preview.
  def preview_button(watch, label)
    url = watch.persisted? ? watch_preview_path(watch) : watches_preview_path

    ui_button label, type: "submit", formaction: url, data: { turbo_frame: "preview", turbo_submits_with: "Looking…" }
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
