# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  :webhook_url, :request_line, :request_headers, :request_body, :response_body, :query_string, :header_value,
  :transform, :last_error, :last_answer, :skip_reason, /\A(body|raw_body|what|link|code|headers)\z/
]

# Whatever a person sets for a destination besides its name, also in a field that comes later. An address can have a key in
# any part of it, and a key can be in the wrong field.
Rails.application.config.filter_parameters += [ /\Adestination\.(?!name\z)/ ]
# What stands on the page of a connection, with the message that a person writes, the pill that they press, and the drafts that
# postie keeps.
Rails.application.config.filter_parameters += [ /\Adraft\b/, /\A(part|kept)\z/ ]
# What a person pastes to make an event, in any shape, which can be a command with passwords, keys and the URL of a source.
# A query string comes to the filter with its names as they were sent, such as paste[text] or paste%5Btext%5D.
Rails.application.config.filter_parameters += [ /\Apaste\b/ ]

# A person is in the change log by their email address, after their name when they have one, and its page asks for them by it.
Rails.application.config.filter_parameters += [ /\A(actor_name|subject_name|details|by)\z/ ]
