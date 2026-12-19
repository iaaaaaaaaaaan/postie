# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc, :webhook_url, "watch.url", "watch.user", :request_body, :response_body, :query_string, :request_line, :request_headers, :header_value, :transform, :last_error, /\A(body|code|headers)\z/
]
