# Leaves a request out of the log, as Rails::Rack::SilenceRequest does, and also the error of one that Rails refuses with
# 4xx, whose message can quote what came, such as a form that is not UTF-8. An error that answers 500 still reaches the log.
class UnloggedRequest < Rails::Rack::SilenceRequest
  def call(env)
    env["action_dispatch.log_rescued_responses"] = false if @path === env["PATH_INFO"]
    super
  end
end
