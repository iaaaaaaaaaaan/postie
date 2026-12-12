Mime::Type.register "application/scim+json", :scim

ActionDispatch::Request.parameter_parsers = ActionDispatch::Request.parameter_parsers.merge(scim: ActionDispatch::Request.parameter_parsers[:json])
