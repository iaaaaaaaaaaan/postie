# AI agents

An AI agent is a kind of [destination](./destinations.md) that subscribes by itself. A person makes it and gives it its access token. The agent signs in to the MCP server of postie at `/mcp`, sees the sources, and asks for one with its URL and its own signing secret, as [MCP Events](https://github.com/modelcontextprotocol/ext-events/blob/main/specification/beta/events/events.mdx) has it. A person approves or refuses that on the page of the agent. What comes before waits, and goes out oldest first.

## Sub-features

- `agents-token` shows the access token once, keeps only its digest, and replaces it after a confirmation.
- `agents-mcp` answers `/mcp` to whoever has the token, and gives anyone else a 401 without a word.
- `agents-check` sends a nonce to the URL of an agent, and takes the subscription only when it comes back.
- `agents-approve` holds the events until a person approves, and sends them oldest first then.
- `agents-refuse` ends a subscription, skips what waits, and tells the agent.
- `agents-own` never sends an agent an event that it caused, where the sender says who acted.
- `agents-cap` sends at most so many events an hour, and holds the rest.
- `agents-end` stops at once when the agent unsubscribes or does not renew in time.
- `agents-editor` shows in the editor the request that the agent would get, and sends it as a test.

## How to get to it (user POV)

- Click **AI agent** on **New destination**.
- Click the name of the agent on **Destinations**. A badge there counts the subscriptions to approve.
- Click a subscription for its transform.
- An agent calls `/mcp` with its token.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.
- The run never had a source, a destination, or an event. Its source gets the ID 1.
- `.claude/skills/verify-postie/bin/agent.rb` stands in for the agent. It makes one call to `/mcp`, and its events go to the fake Slack, which also answers the check of the URL.

- **Create.** Make an agent that acts as `triage-bot`, reload its page, and make a source. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:AI agent" "see:Acts as" "fill:Name=Triage agent" "fill:Acts as=triage-bot" "click:Create destination" "see:Copy the token now." "shot:agent-created" "visit:/destinations" "click:Triage agent" "see:postie showed the token once" "nosee:pmcp_" "shot:agent-reloaded" "visit:/sources/new" "fill:Name=repos" "click:Create source" "see:Created repos." "shot:agent-source"`. Output ends `OK title="repos · Postie"`.
- **Token.** Keep the token for the agent. Run `grep -o 'pmcp_[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/agent-created.html | head -1 > tmp/verify/<RUN_ID>/agent_token`.
- **Strangers.** Call without a token. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /mcp agent-stranger --json '{"jsonrpc":"2.0","id":1,"method":"server/discover"}'`. Stdout is `401`, and `agent-stranger.body.txt` is empty.
- **Subscribe.** See what there is, and ask for it. Run `.claude/skills/verify-postie/bin/agent.rb <RUN_ID> list`, then `.claude/skills/verify-postie/bin/agent.rb <RUN_ID> subscribe 1`. Both print `200` first. The first lists `webhook.received` with the source `repos`, the second has `"throttled": true` and `"postie/approval": "waiting"`.
- **Events.** Send three webhooks, the second one caused by the agent. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/agent-source.html > tmp/verify/<RUN_ID>/hook; for login in ana triage-bot ben; do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" agent-event -H 'x-github-event: issues' --json "{\"action\":\"opened\",\"sender\":{\"login\":\"$login\"}}"; done; sleep 2; grep -c postie-event tmp/verify/<RUN_ID>/slack.log`. Stdout has `202` three times, then `0`.
- **Approve.** See the address without the key, and approve. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:1 subscription to approve" "click:Triage agent" "see:/agent?key=••••••••" "nosee:demo-key" "see:Waits for approval · 3 held" "shot:agent-waiting" "click:Approve and send 3" "see:3 events go out now, oldest first." "shot:agent-approved"`. Output ends `OK title="Edit destination · Postie"`.
- **Delivered.** Check what the agent got, as the agent would. Run `sleep 2; ruby -rjson -ropenssl -e 'File.foreach("tmp/verify/<RUN_ID>/slack.log") { |line| r = JSON.parse(line); puts [ r["message"].values_at("type", "eventId").compact, r["message"].dig("data", "sender", "login"), r["signature"] == "v1," + [ OpenSSL::HMAC.digest("SHA256", "a" * 32, r.values_at("id", "timestamp", "body").join(".")) ].pack("m0") ].join(" ") }'`. Stdout is `verification  true`, `postie-event-1 ana true`, `postie-event-3 ben true`.
- **Editor.** Open the subscription, see why its own event does not go, and send another as a test. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "size:1440x900" "visit:/connections" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:repos to Triage agent" "click:#2" "wait:postie never sends an agent its own doing." "shot:agent-own" "click:#3" "wait:x-mcp-subscription-id" "click:Send test" "wait:Test accepted" "shot:agent-tested"`. Output ends `OK title="Edit connection · Postie"`.
- **Cap.** Let 10 events an hour through, and send 12. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Triage agent" "select:10@Most events an hour" "click:Save the most events an hour for repos to Triage agent" "see:Triage agent takes 10 events an hour from repos now."`, then `for n in $(seq 12); do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" agent-event --json "{\"n\":$n}"; done; sleep 4; grep -c '"postie-event' tmp/verify/<RUN_ID>/slack.log`. The last line is `10`.
- **Reload.** Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Triage agent" "see:Triage agent takes 10 an hour from repos. Holding 4." "shot:agent-full"`. Output ends `OK title="Edit destination · Postie"`.
- **Refuse.** Refuse it, and let the agent ask again. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Triage agent" "click:Refuse repos to Triage agent" "shot:agent-refuse" "click:Refuse subscription" "see:Refused repos to Triage agent." "shot:agent-refused"; .claude/skills/verify-postie/bin/agent.rb <RUN_ID> subscribe 1; grep -c terminated tmp/verify/<RUN_ID>/slack.log`. The agent gets the code `-32024`, and the last line is `1`.
- **Log.** Count the lines of the server log that have a secret. Run `grep -cE "pmcp_|whsec_|demo-key" tmp/verify/<RUN_ID>/server.log`. Stdout is `0`.
- **Proof.** Cite `agent-*.png`, `agent-stranger.status.txt`, and the output of **Subscribe**, **Delivered** and **Log**.

## Gotchas

- `agent-created.html` in the evidence has the access token of the run. It is worth nothing once the run stops.
- Production takes only `https://` URLs at public addresses. A run also takes the URL of its fake Slack.
- postie checks the URL of an agent at most 5 times a minute. A sixth new URL gets `-32025`.
- A subscription ends a day after the agent last renewed it. Run **Subscribe** again to renew it.
- `click:Refuse repos to Triage agent` opens a dialog. `click:Refuse subscription` confirms it.
