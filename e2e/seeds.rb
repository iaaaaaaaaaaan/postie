require "open3"
require_relative "postie"

class Postie
  # Runs a file of e2e/seeds with the models of postie, for a journey that starts later than an empty postie.
  def seed(name)
    output, status = Open3.capture2e(environment.merge("SLACK_URL" => slack.url), "bin/rails", "runner", "e2e/seeds/#{name}.rb")
    raise "The seed #{name} failed:\n#{output}" unless status.success?
  end
end
