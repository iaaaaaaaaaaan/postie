# Message history and changed shapes

The editor of a [connection](./connections.md) keeps the last 20 messages that somebody saved, under **History**. **Use this version** puts one into the editor as a draft, so the preview shows what it does before anyone saves it. Once a minute, postie also compares the new events of each source with the ones before. When a field that a message reads is gone, the wire and the editor say since when, and how many messages went out with a blank. When the value moved to another field, and the message does what it did with that one, a button opens the editor with the new field in the draft.

## Sub-features

- `history-list` shows who saved each version, what changed, and when.
- `history-use` makes a version the draft, and **Back to your draft** brings back what was there, also after the browser's Back button. The code or the steps above show what came back, so nothing else says it.
- `history-kind` says when a version was made for another kind of destination.
- `shape-lost` says which field is gone, and what became of the messages.
- `shape-half` stays open after a save with which the message still misses something, sends nothing, or has a new blank.
- `shape-fix` reads the new field in the draft, and a save settles the alarm.
- `shape-close` closes the alarm with **Got it**.
- `shape-wire` has the alarm on the wire, for all connections of a source, and names the connections in the navigation. **Got it** is there once no message reads the field.

## How to get to it (user POV)

- Click **Connections**, and the name of a connection. **History** is below the steps or the code, once there is an earlier version. An alarm is above the panes, and **The wire** has a row for its source.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`. Replace `<SLACK>` below with the `SLACK` that it printed.
- The run never had a source, a destination, or an event.

- **Create.** Create a source, a destination, and a connection in JavaScript. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources/new" "fill:Name=github" "click:Create source" "see:Listening for the first webhook" "shot:history-source" "click:Destinations" "click:New destination" "fill:Name=deploys" "fill:Webhook URL=<SLACK>/services/deploys" "click:Create destination" "see:Created deploys." "click:Connections" "click:New connection" "click:JavaScript" 'fill:JavaScript=return { text: `By ${body.sender.login}` }' "click:Create connection" "see:Created github to deploys."`. Output ends `OK title="Connections · Postie"`.
- **Sender.** Write a script that sends webhooks which name a person under a key. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/history-source.html | head -1 > tmp/verify/<RUN_ID>/hook; echo 'for n in $(seq $1); do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" history-$2 --json "{\"action\":\"opened\",\"number\":$n,\"$2\":{\"login\":\"$3\"}}"; echo; done | sort | uniq -c' > tmp/verify/<RUN_ID>/send.sh`.
- **Usual.** Send 32 webhooks with `sender`. Run `sh tmp/verify/<RUN_ID>/send.sh 32 sender octocat`. Every answer is `202`.
- **Changed.** Send four with `actor`, two of them a minute later, and wait for the job. Run `sh tmp/verify/<RUN_ID>/send.sh 2 actor octocat; sleep 62; sh tmp/verify/<RUN_ID>/send.sh 2 actor octocat; sleep 75`. It takes about 2 minutes and 20 seconds.
- **Alarm, half, fix, and settled.** See the alarm on the wire. Save a message that has another blank, and bring the first version back. Then press the button in the editor, save, and close the alarm. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/" "see:The message to deploys reads sender.login, so 4 messages failed." "shot:history-wire" "click:Use actor.login instead" "wait:By octocat" "visit:/connections/1/edit" 'fill:JavaScript=return { text: `By ${body.buyer}` }' "click:Save" "see:Updated github to deploys." "visit:/connections/1/edit" "see:This message no longer reads it, but it goes out with a blank where it had none." "shot:history-half" "toggle:History" "see:admin@example.com changed the code" "shot:history-versions" "click:Use this version" "see:This version is now the draft." "see:In the draft" "shot:history-old-draft" "click:Save" "see:Updated github to deploys." "visit:/connections/1/edit" "see:A field is missing from the events of github" "see:opened events have come without sender.login, and with actor.login instead. This message reads sender.login, so 4 messages failed." "wait:Line 1: cannot read property 'login' of undefined" "shot:history-lost-field" "click:Use actor.login instead" "see:The draft reads actor.login now." "wait:By octocat" "see:are from before actor.login" "shot:history-fixed-draft" "click:Save" "see:Updated github to deploys." "visit:/" "see:The message to deploys no longer misses it." "shot:history-wire-settled" "visit:/connections/1/edit" "see:This message no longer misses it." "shot:history-settled" "click:Got it" "nosee:A field is missing"`. Output ends `OK title="github to deploys · Postie"`.
- **Stored value.** Read what postie stored. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Connection.sole.transform["code"], Connection.sole.versions.count, LostField.order(:path).pluck(:path, :moved_to, :standing)'`. Output has `body.actor.login` in the code, `4` versions, and `settled` for `body.sender` and for `body.sender.login`.
- **Slack.** Send one more, and read what Slack got. Run `sh tmp/verify/<RUN_ID>/send.sh 1 actor octocat; sleep 3; tail -1 tmp/verify/<RUN_ID>/slack.log`. The line has `"message":{"text":"By octocat"}`.
- **Proof.** Cite `history-*.png`, the output of **Stored value**, and the last line of `slack.log`.

## Gotchas

- An alarm needs 30 events with the field, and then three in a row without it, over a minute or more, while something new is in its place. When nothing is, it takes 30 events over a day.
- postie looks at an event five seconds after it came, and once a minute, so wait more than a minute before you look.
- Only the events since the last save of the message count as blanks.
- A field that comes back takes its alarm away, also one that nobody closed.
- A button offers a new field only when no other fits, its values are like the ones before, and the message then does for recent events what it did. So send the same people, or at least five different ones, under the new key.
- **Got it** is for the message as it is. When a save brings the missing field back into the message, the alarm opens again and counts from zero.
- **Send a sample** and repeats of a webhook teach postie nothing about a shape.
- The server runs code after the page, so wait for its result with `wait:`.
