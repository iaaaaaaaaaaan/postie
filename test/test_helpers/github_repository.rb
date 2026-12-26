require "net/http"
require "openssl"
require "securerandom"

# A repository on GitHub, as a service that takes its webhooks sees it. Its payloads are shorter than those of GitHub, and have no
# field that GitHub does not send.
#
# https://docs.github.com/en/webhooks/using-webhooks/creating-webhooks#creating-a-repository-webhook
# https://docs.github.com/en/rest/repos/webhooks#create-a-repository-webhook
# https://docs.github.com/en/webhooks/webhook-events-and-payloads
class GithubRepository
  ID, HOOK_ID = 186853261, 109948940

  # Under Add webhook, only the URL has to be filled in. GitHub signs nothing then, sends JSON in a form field, and tells of pushes
  # only. It sends a ping at once.
  def add_webhook(url, by:, secret: nil, events: %w[ push ])
    @url, @secret = url, secret
    hook = { type: "Repository", id: HOOK_ID, name: "web", active: true, events:, config: { content_type: "form", insecure_ssl: "0", url: } }
    send_webhook "ping", by:, zen: "Keep it logically awesome.", hook_id: HOOK_ID, hook:
  end

  def push(message, by:)
    before, after = commits
    commit = { id: after, message:, url: "https://github.com/acme/shop/commit/#{after}", author: { name: by } }
    send_webhook "push", by:, ref: "refs/heads/main", before:, after:, commits: [ commit ], head_commit: commit, pusher: { name: by }
  end

  def open_pull_request(number, title, by:)
    send_webhook "pull_request", by:, action: "opened", number:, pull_request: pull_request(number, title)
  end

  # GitHub tells of each push to the branch of an open pull request.
  def push_to_pull_request(number, title, by:)
    before, after = commits
    send_webhook "pull_request", by:, action: "synchronize", number:, before:, after:, pull_request: pull_request(number, title)
  end

  # GitHub has no action for a merge. It closes the pull request.
  def merge_pull_request(number, title, by:)
    send_webhook "pull_request", by:, action: "closed", number:, pull_request: { **pull_request(number, title), state: "closed", merged: true }
  end

  private
    # postie answers a webhook that it made an event of with 202.
    def send_webhook(event, by:, **payload)
      body = URI.encode_www_form(payload: { **payload, repository:, sender: { login: by } }.to_json)
      answer = Net::HTTP.post(URI(@url), body, { **headers(event), **signatures(body) })
      raise "postie answered #{answer.code} to a #{event} from GitHub: #{answer.body}" unless answer.code == "202"
    end

    def headers(event)
      {
        "content-type" => "application/x-www-form-urlencoded", "user-agent" => "GitHub-Hookshot/044aadd",
        "x-github-event" => event, "x-github-delivery" => SecureRandom.uuid, "x-github-hook-id" => HOOK_ID.to_s,
        "x-github-hook-installation-target-type" => "repository", "x-github-hook-installation-target-id" => ID.to_s
      }
    end

    def signatures(body)
      return {} unless @secret

      { "x-hub-signature" => "sha1", "x-hub-signature-256" => "sha256" }.transform_values { "#{it}=#{OpenSSL::HMAC.hexdigest(it, @secret, body)}" }
    end

    def commits = Array.new(2) { SecureRandom.hex(20) }

    def repository = { id: ID, name: "shop", full_name: "acme/shop", html_url: "https://github.com/acme/shop" }

    def pull_request(number, title)
      id = 279147396 + number
      { id:, node_id: [ "011:PullRequest#{id}" ].pack("m0"), html_url: "https://github.com/acme/shop/pull/#{number}", number:, state: "open", title:, merged: false }
    end
end
