module DestinationsHelper
  # In no language in particular, for whoever runs the endpoint.
  SIGNATURE_CHECK = <<~CODE.chomp
    key = base64_decode(secret.remove_prefix("whsec_"))
    signed = id + "." + timestamp + "." + body
    mac = base64(hmac_sha256(key, signed))
    ok = signature.split(" ").includes("v1," + mac)
  CODE

  SAVED = "Saved. Paste to replace it."

  # A field of the setup of a destination.
  def setup_field(form, field, autofocus: false)
    options = { hint: hint_of(form.object, field), required: !field.optional, placeholder: field.placeholder }
    options = secret_options(form.object, field, **options) if field.secret
    options.merge!(more: field.more, autofocus:, autocomplete: "off", spellcheck: "false")

    case field.as
    when :select then form.select field.name, field.choices.invert, {}, hint: field.hint, data: { setup_target: "choice", action: "setup#choose" }
    when :password then form.password_field field.name, **options, autocomplete: "new-password"
    when :url then form.url_field field.name, **options
    when :email then form.email_field field.name, **options
    when :text then form.text_field field.name, **options
    when :number then form.text_field field.name, **options, class: "input-number" # as text, so postie says itself what is wrong with it
    end
  end

  private
    # The secret is never in the page, only whether it is saved.
    def secret_options(destination, field, hint:, placeholder:, required:)
      kept = destination.keeps?(field.name)
      again = "Nothing was saved, so paste it again." if destination.pasted?(field.name)

      { value: nil, required: required && !kept, placeholder: kept ? SAVED : placeholder, hint: safe_join([ again, hint ].compact, " ").presence }
    end

    # The guide is in a tab of its own, because a person comes back from it with a value for this form.
    def hint_of(destination, field)
      return field.hint unless field.guide

      safe_join([ field.hint, link_to("How to make a webhook in #{destination.who}", field.guide, class: "link", target: "_blank", rel: "noreferrer") ], " ")
    end
end
