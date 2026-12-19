# Rails reads the parameters of every request before postie knows who sent it, even for a page that does not exist. 1 MB of JSON
# keeps it busy for seconds, so it reads none. Only SCIM takes JSON, and reads it itself once the token is right.
ActionDispatch::Request.parameter_parsers = {}

# Each pair of brackets in the name of a parameter makes one more hash. The names in postie's forms have at most three.
Rack::Utils.param_depth_limit = 8
