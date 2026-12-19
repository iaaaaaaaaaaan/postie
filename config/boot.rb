# Docker Compose, Kamal and an env file pass a variable that is not set as an empty one.
ENV.delete_if { |_, value| value.b.strip.empty? }

# Rack reads at most 16 MiB of the fields of a form with parts, and has only this variable for it. SendGrid sends a mail of up to 30 MB in one.
ENV["RACK_MULTIPART_BUFFERED_UPLOAD_BYTESIZE_LIMIT"] ||= (40 * 1024 * 1024).to_s

ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)

require "bundler/setup" # Set up gems listed in the Gemfile.
require "bootsnap/setup" # Speed up boot time by caching expensive operations.
