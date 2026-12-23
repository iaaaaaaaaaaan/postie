# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc, :webhook_url, :request_body, :response_body, :query_string, :request_line, :request_headers, :header_value, :transform, :last_error, :skip_reason, /\A(body|raw_body|code|headers)\z/
]

# Whatever a person sets for a destination or for a watched URL besides its name, also in a field that comes later. An
# address can have a key in any part of it, and a key can be in the wrong field.
Rails.application.config.filter_parameters += [ /\A(?:destination|watch)\.(?!name\z)/ ]
# What a person pastes to make an event, in any shape, which can be a command with passwords, keys and the URL of a source.
# A query string comes to the filter with its names as they were sent, such as paste[text] or paste%5Btext%5D.
Rails.application.config.filter_parameters += [ /\Apaste\b/ ]
# The lines of the queries have the columns alone. These two are typed and are not encrypted.
Rails.application.config.filter_parameters += [ /\A(?:items|id)_path\z/ ]

# A person is in the change log by their email address, after their name when they have one.
Rails.application.config.filter_parameters += [ /\A(actor|subject)_name\z/ ]
