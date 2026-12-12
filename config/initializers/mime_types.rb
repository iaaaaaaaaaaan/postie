# Be sure to restart your server when you modify this file.

# SCIM (RFC 7644) sends JSON with a media type of its own.
Mime::Type.register "application/scim+json", :scim

ActionDispatch::Request.parameter_parsers = ActionDispatch::Request.parameter_parsers.merge(scim: ActionDispatch::Request.parameter_parsers[:json])
