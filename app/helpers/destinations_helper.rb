module DestinationsHelper
  SAVED = "Saved. Paste a new one to replace it."

  # A field of the setup of a destination. A secret is never in the page, only that it is saved.
  def setup_field(form, field)
    saved = form.object.saved?(field)
    options = { hint: field.hint, required: !(field.secret && saved), autocomplete: "off", spellcheck: "false", placeholder: field.placeholder }
    options.merge!(value: nil, placeholder: (SAVED if saved) || field.placeholder) if field.secret

    case field.as
    when :select then form.select field.name, field.choices.invert, {}, hint: field.hint, data: { setup_target: "choice", action: "setup#choose" }
    when :password then form.password_field field.name, **options, autocomplete: "new-password"
    when :url then form.url_field field.name, **options
    when :text then form.text_field field.name, **options
    end
  end
end
