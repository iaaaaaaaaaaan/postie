# Failures

When messages did not get through, the wire has one card for each cause: a destination that refuses, a destination that is down, a transform that makes no message, or a connection that moved to another destination. The card says what happened, since when, how many deliveries it is about and what to do. A signed-in user repairs it, sends one message as a check, and the others follow when it arrived. A user can also let go of what nobody needs, and choose events to send again.

## Sub-features

- `failures-card` has one card for each cause on the wire, whatever the number of events, and up to three cards before a list. A card asks for more memory only for the deliveries whose transform the server stopped when it ran out of memory.
- `failures-list` says in the list of connections, and on the page of a connection, how many of its deliveries failed and for what, with the way to the card. The navigation counts the same connections.
- `failures-check` sends one message first. When it arrives, the others follow, oldest first. When it fails, nothing else goes out, and the card says why.
- `failures-repair` leads from the card to the destination or connection, and after a save back to the wire.
- `failures-dismiss` lets go of failed deliveries, all of a cause or one of an event, which ends the trouble.
- `failures-choose` holds the wire still while a user ticks events, and then says for each connection what goes, before it goes.
- `failures-twice` sends an event that arrived a second time, and its page says so, and who asked.

## How to get to it (user POV)

- Sign in. The cards are at the top of the wire.
- Click the name of a destination under **The wire** in the navigation, which names those in trouble.
- On **Connections**, click what the row of a failing connection says. The page of that connection says the same.
- For a choice of events, click **Send events again…** on the wire.
- On an event, click **Send again** or **Mark as not needed** at one of its deliveries.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com`, `PASSWORD=postie-development` and `SLACK=<URL>`.
- The run never had a source, a connection, or an event.

- **Connect.** Connect a source to a channel. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources/new" "fill:Name=github" "click:Create source" "see:Listening for the first webhook" "shot:failures-source" "visit:/destinations/new" "fill:Name=deploys" "fill:Webhook URL=<SLACK>/services/deploys" "click:Create destination" "see:Created deploys." "visit:/connections/new" "see:On webhook" "click:Create connection" "see:Created github to deploys."`. Output ends `OK title="The wire · Postie"`.
- **First message.** Save the URL of the source, and send one webhook, which arrives. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/failures-source.html | head -1 > tmp/verify/<RUN_ID>/hook`, then `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" failures-hook-1 --json '{"type":"invoice.paid","number":1}'`. Stdout is `202`.
- **Fail.** Point the destination at a channel that does not exist, and send three webhooks. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:deploys" "fill:Webhook URL=<SLACK>/status/404" "click:Save" "see:Updated deploys."`, then `for n in 2 3 4; do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" failures-hook-$n --json "{\"type\":\"invoice.paid\",\"number\":$n}"; done`. Output of the first ends `OK title="Destinations · Postie"`, and stdout of each other is `202`.
- **Check without a repair.** Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "wait:3 deliveries failed" "see:deploys does not take what postie sends" "shot:failures-card" "click:Send all 3 again" "wait:The check failed at" "see:Nothing else went out." "see:3 deliveries failed" "shot:failures-check-failed"`. Output ends `OK title="The wire · Postie"`. The log of the stand-in for Slack has five messages: the first, three from the webhooks, and one from the check.
- **From the list of connections.** Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/connections" "see:1 of 1 failing" "see:Failing · 3 failed" "shot:failures-list" "click:github to deploys" "see:Edit connection" "see:Failing · 3 failed" "click:deploys does not take what postie sends" "see:Send all 3 again" "see:Failed at deploys" "shot:failures-list-card"`. Output ends `OK title="The wire · Postie"`.
- **Repair, and send the rest.** Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Edit deploys" "fill:Webhook URL=<SLACK>/services/deploys" "click:Save" "see:Updated deploys." "path:/" "click:Send all 3 again" "wait:deploys delivers again" "see:3 deliveries that had failed arrived." "shot:failures-recovered"`. Output ends `OK title="The wire · Postie"`. The log has three messages more, for the events 2, 3 and 4 in this order, at least a second apart.
- **A second time, on purpose.** Choose the newest event, which arrived. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/4" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Send again" "see:1 arrived already: github to deploys" "see:so deploys gets it twice." "shot:failures-plan" "click:Send again" "see:Sending 1 delivery again." "wait:sent the event a second time at" "shot:failures-twice"`. Output ends `OK title="Event 4 · Postie"`.
- **Choose.** Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Send events again…" "see:Send events again" "check:All on this page" "see:4 of 4 chosen" "shot:failures-choose" "click:Go on" "see:Send 4 events again" "see:4 arrived already: github to deploys" "shot:failures-choose-plan"`. Output ends `OK title="Send events again · Postie"`, and nothing went out.
- **Fail once more.** Break the destination again, send a webhook, and read the question of the card. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:deploys" "fill:Webhook URL=<SLACK>/status/404" "click:Save" "see:Updated deploys." "click:The wire" "run:.claude/skills/verify-postie/bin/verify http <RUN_ID> \"\$(cat tmp/verify/<RUN_ID>/hook)\" failures-hook-5 --json '{\"type\":\"invoice.paid\",\"number\":5}'" "wait:1 delivery failed" "click:Mark as not needed" "see:Mark this one as not needed?" "shot:failures-dialog" "click:Cancel"`. Output ends `OK title="The wire · Postie"`.
- **Let go.** Let go of it on the page of its event. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/5" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Mark as not needed" "see:marked it as not needed at" "shot:failures-let-go" "click:Back to the wire" "nosee:does not take what postie sends" "nosee:1 failed" "shot:failures-no-card"`. Output ends `OK title="The wire · Postie"`.
- **Stored value.** Read the deliveries and the causes from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Delivery.order(:id).pluck(:event_id, :status, :resent_by_id, :resend_of_id, :dismissed_by_id), Cause.order(:id).map { [ it.reason, it.settled_at.present? ] }'`. Output is `[[1, "delivered", nil, nil, nil], [2, "delivered", 1, nil, nil], [3, "delivered", 1, nil, nil], [4, "delivered", 1, nil, nil], [4, "delivered", 1, 4, nil], [5, "dismissed", nil, nil, 1]]`, then `[["setup", true], ["setup", true]]`.
- **Proof.** Cite `failures-*.png` and the log of the stand-in for Slack.

## Gotchas

- A check sends one real message, also when nothing is repaired yet.
- Until a postie has delivered its first message, the guide of the first run speaks for its newest failure. A cause with no other failure has no card then.
- While a dialog is open, the wire does not read itself again. It catches up when the dialog closes.
- The card **delivers again** stays for 10 minutes, and goes away sooner when the same destination fails again.
- `failures-source.html` in the evidence has the secret URL. It stops working when the run stops.
