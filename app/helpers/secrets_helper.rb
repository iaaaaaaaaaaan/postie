module SecretsHelper
  SAVED = "Saved. Paste to replace it."

  # What the field of a secret needs. The secret is never in the page, only whether it is saved.
  def secret_options(record, secret, hint: nil, placeholder: nil, required: true)
    kept = record.keeps?(secret)
    again = "Nothing was saved, so paste it again." if record.pasted?(secret)

    { value: nil, required: required && !kept, placeholder: kept ? SAVED : placeholder, hint: safe_join([ again, hint ].compact, " ").presence }
  end
end
