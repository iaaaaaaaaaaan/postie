#!/usr/bin/env ruby
require_relative "../../../../test/test_helpers/fake_slack"

dir = ARGV.fetch(0)
log = File.open(File.join(dir, "slack.log"), "a")
log.sync = true

slack = FakeSlack.new
File.write(File.join(dir, "slack_url"), slack.url)
loop { log.puts JSON.generate(slack.messages.pop) }
