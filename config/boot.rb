# Docker Compose, Kamal and an env file pass a variable that is not set as an empty one.
ENV.delete_if { |_, value| value.b.strip.empty? }

ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)

require "bundler/setup" # Set up gems listed in the Gemfile.
require "bootsnap/setup" # Speed up boot time by caching expensive operations.
