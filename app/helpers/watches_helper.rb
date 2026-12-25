module WatchesHelper
  def sign_in_field(form, field)
    options = { spellcheck: "false", data: { action: "preview#clear" } }

    if field.in?(Watch::SignIn::SECRETS.values.flatten)
      form.password_field field, **options, **secret_options(form.object, field, hint: (SavedSecrets::HIDDEN_USER if field == "user")), autocomplete: "new-password"
    else
      form.text_field field, **options, required: true, autocomplete: "off"
    end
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

  def next_look(watch)
    watch.next_look_at.past? ? "Now" : shown_time(watch.next_look_at, :date_and_second)
  end

  def next_look_in_words(watch)
    "postie checks the URL again #{watch.next_look_at.past? ? "now" : "in #{span watch.next_look_at - Time.current}"}."
  end

  # After failures, or because the other side asked for it.
  def waits_longer?(watch, last_look)
    watch.failing? && watch.next_look_at - last_look.created_at > watch.every.minutes + 1.minute
  end

  def how_often(watch, last_look)
    "every #{minutes watch.every}#{" while it works" if waits_longer?(watch, last_look)}"
  end

  def what_comes_after_failure(watch, last_look)
    waits_longer?(watch, last_look) ? "postie waits longer than usual before the next check." : "postie tries again with the next check."
  end

  def minutes(number)
    pluralize number_with_delimiter(number), "minute"
  end

  def item_title(item)
    Source::Kind::WATCHED.event_name(Webhook.new(body: item.body)) || "Item #{item.id.truncate(255)}"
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
