# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc, :webhook_url, "watch.url", "watch.user", :request_body, :response_body, :query_string, :request_line, :request_headers, :header_value, :transform, :last_error, /\A(body|code|headers)\z/
]

# Whatever a person sets for a destination besides its name, also for a kind that comes later. An address can have a key in
# any part of it, and a key can be in the wrong field.
Rails.application.config.filter_parameters += [ /\Adestination\.(?!name\z)/ ]

# A person is in the change log by their email address.
Rails.application.config.filter_parameters += [ /\A(actor|subject)_name\z/ ]
