# Connections

`/connections` lists the connections of postie. A connection joins a [source](./sources.md) to a [destination](./destinations.md), and holds a flow of steps. For each webhook of the source, postie runs the flow, and its Send posts a message to the Slack channel of the destination. The editor of a connection runs the same flow on the recent events of the source, and shows what postie would post for each. The screen of the [event](./events.md) shows the result. A signed-in user can create, edit, and delete connections.

## Sub-features

- `connections-needs` leads to a new source or a new destination when there is none.
- `connections-create` creates a connection. Its flow starts as one Send, with a message that works for any webhook.
- `connections-preview` shows, for each recent event of the source, whether the flow sends it, skips it, or fails, and the message that Slack would get.
- `connections-deliver` sends a message to Slack for each webhook.
- `connections-fail` shows on the event why Slack did not accept the message.
- `connections-skip` sends nothing when the flow ends before a Send, for example at an **Only continue if** step.
- `connections-edit` changes the source, the destination, or the flow of a connection.
- `connections-pause` pauses a connection, in the list or on its page. postie still takes every event, and the deliveries wait. **Resume** sends them, oldest first.
- `connections-held` says in the list and on the page of a connection what waits and why. So do the wire and the page of an event that waits. [Deliveries](./deliveries.md) covers a destination that is down.
- `connections-bundle` sends a burst, such as more than 5 events within a minute, as one message that lists the events. [Chats and mail](./chats.md) shows it for the other kinds. The editor shows that message. An issue tracker, a queue, a bucket and an HTTP endpoint get each event by itself, and there the editor says why.
- `connections-delete` deletes a connection and its deliveries after a confirmation.

## How to get to it (user POV)

- Click **Connections** in the navigation. On a phone, click **Connect** in the bar at the bottom.
- Click **New connection** on **Connections**, or click the name of a connection.
- Click **Pause** or **Resume** next to a connection in the list, or above its editor.
- Switch on **Bundle a burst** under **Output** in the editor of a connection to a chat or a mailbox.
- Click **Delete** on a connection.
- Open an event to see its **Deliveries**.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`. Replace `<SLACK>` below with the `SLACK` that it printed.
- The run never had a source, a destination, or an event.

- **Create.** Start without a source and a destination, create both, and create a connection with the starter flow. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/connections" "see:No connections yet" "click:New connection" "see:No sources yet" "shot:connection-no-source" "click:New source" "fill:Name=github" "click:Create source" "see:Created github." "shot:connection-source" "click:Connections" "click:New connection" "see:No destinations yet" "shot:connection-no-destination" "click:New destination" "fill:Name=deploys" "fill:Webhook URL=<SLACK>/services/deploys" "click:Create destination" "see:Created deploys." "click:Connections" "click:New connection" "see:On webhook" "see:No events yet" "shot:connection-new" "click:Create connection" "see:Created github to deploys." "shot:connection-created"`. Output ends `OK title="Connections · Postie"`.
- **URL.** Save the path of the source's URL for the next commands. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/connection-source.html > tmp/verify/<RUN_ID>/hook`. The file has one line.
- **Deliver.** Send a webhook. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" connection-deliver --json '{"note":"hello"}'`. Stdout is `202`.
- **Delivered.** See the result, then make the next message fail. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/1" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events/1" "see:Delivered" "shot:connection-delivered" "click:Destinations" "click:deploys" "fill:Webhook URL=<SLACK>/status/404" "click:Save" "see:Updated deploys."`. Output ends `OK title="Destinations · Postie"`.
- **Fail.** Send a webhook. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" connection-fail --json '{"note":"hello"}'`. Stdout is `202`.
- **Failed.** See the result, then let only releases through. The editor shows the two events, and that the new rule skips them. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/2" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events/2" "see:Slack answered 404" "see:no_service" "shot:connection-failed" "click:Connections" "path:/connections" "click:github to deploys" "see:2 events" "see:postie would post this to Slack" "shot:connection-preview" "click:Add a step here" "click:Only continue if" "click:+ Rule" "fill:Search fields=note" "click:note" "fill:Value=release" "see:0 of 2 pass" "see:2 skip" "shot:connection-filter" "click:Save" "see:Updated github to deploys."`. Output ends `OK title="Connections · Postie"`.
- **Skip.** Send a webhook. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" connection-skip --json '{"note":"hello"}'`. Stdout is `202`.
- **Skipped, light and dark.** See the result on the wire and on the event, at desktop and phone width. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "scheme:light" "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/" "see:Skipped" "shot:connection-skipped-row" "size:390x844" "scheme:dark" "visit:/events/3" "see:Skipped" "shot:connection-skipped-phone"`. Output ends `OK title="Event 3 · Postie"`.
- **Slack.** Read what Slack received, and keep it as evidence. Run `tee tmp/verify-evidence/<RUN_ID>/connection-slack.log < tmp/verify/<RUN_ID>/slack.log`. Stdout has two lines. The first has `"status":200,"message":{"text":"New event from *github*: <http://localhost:<PORT>/events/1|View>"}`, where `<PORT>` is the port of the run. The second has `"status":404` and the same message for event 2. Event 3 has no line.
- **Stored value.** Read the deliveries from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Delivery.order(:id).pluck(:status, :last_error)'`. Output is `[["delivered", nil], ["failed", nil], ["skipped", nil]]`.
- **Pause.** Let all events through again, at a channel that takes them, then pause. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:deploys" "fill:Webhook URL=<SLACK>/services/deploys" "click:Save" "see:Updated deploys." "click:Connections" "path:/connections" "click:github to deploys" "see:3 events" "fill:Value=hello" "see:3 of 3 pass" "see:3 send" "click:Save" "see:Updated github to deploys." "click:Pause" "see:New events wait here until you resume." "shot:connection-paused"`. Output ends `OK title="Connections · Postie"`.
- **Wait.** Send two webhooks. Run `for number in 4 5; do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" connection-wait --json '{"note":"hello"}'; done`. Stdout is `202` twice. `slack.log` still has two lines.
- **Resume.** See what waits, change the rule without saving it, and resume on the page of the connection. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/connections" "see:Paused · 2 held" "see:2 deliveries wait here, and new events join them." "shot:connection-held" "visit:/events/4" "see:Its connection is paused, so it waits until someone resumes it." "shot:connection-held-event" "click:The wire" "see:2 deliveries wait here, and new events join them." "shot:connection-held-wire" "visit:/connections" "click:github to deploys" "see:5 events" "fill:Value=changed" "see:0 of 5 pass" "click:Resume and send 2" "nosee:Paused" "see:0 of 5 pass" "shot:connection-resumed"`. Output ends `OK title="Edit connection · Postie"`. The rule that nobody saved is still there. `slack.log` now has events 4 and 5 too, in this order, since the saved rule lets them through.
- **Bundle.** Switch bursts on and see the message. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/connections" "click:github to deploys" "see:Off: each event goes to deploys as a message of its own." "check:Bundle a burst" "select:3@More than" "see:The first 3 events in a minute go to deploys one by one." "see:5 events from github" "shot:connection-bundle" "click:Save" "see:Updated github to deploys."`. Output ends `OK title="Connections · Postie"`. Wait a minute, so that events 4 and 5 don't count, then send 8 webhooks. Run `sleep 60; for number in $(seq 6 13); do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" connection-burst --json '{"note":"hello"}'; done`.
- **Bundled.** After 65 s, run `tail -4 tmp/verify/<RUN_ID>/slack.log | tee -a tmp/verify-evidence/<RUN_ID>/connection-slack.log`. Stdout has events 6, 7 and 8 in a message each, and a minute after event 6 one message that starts with `5 events from github` and lists events 9 to 13. Then read the page of one of them. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/9" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events/9" "see:Delivered" "see:It went out in one message with 4 other events." "shot:connection-bundled"`. Output ends `OK title="Event 9 · Postie"`.
- **Delete.** Start to delete the connection, cancel, then delete it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github to deploys" "click:Delete" "see:Delete this connection?" "shot:connection-delete" "click:Cancel" "nosee:Delete this connection?" "click:Delete" "click:Delete connection" "see:Deleted github to deploys." "shot:connection-deleted" "visit:/events/1" "see:No connection sent this event."`. Output ends `OK title="Event 1 · Postie"`.
- **Proof.** Cite `connection-*.png`, `connection-*.status.txt`, `connection-slack.log`, and the output of **Stored value**.

## Gotchas

- `connection-source.html` in the evidence has the secret URL of the source. It stops working when the run stops.
- A job sends the message after postie answers `202`, so the event can show **Queued** for a moment. The page updates itself.
- When Slack answers `429` or `5xx`, does not answer in time, or cannot be reached, the delivery is **Retrying**, and postie tries again later. [Deliveries](./deliveries.md) covers it. Any other answer, and a TLS error, fail the delivery at once, and a failed delivery stays failed until someone sends it again or lets go of it. [Failures](./failures.md) covers both.
- The fake Slack logs each message that it receives with the status of its answer, even when it answers with an error.
- `click:Delete` opens a dialog. `click:Delete connection` confirms it.
- The editor loads the recent events after the page, so wait with `see:` for a count such as `2 events` before you read a result.
- Below 900px the editor shows one pane at a time. Click **Input**, **Transform**, or **Output** to switch.
