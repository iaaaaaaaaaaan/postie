# Connections

`/connections` lists the connections of postie. A connection joins a [source](./sources.md) to a [destination](./destinations.md), and holds the template of a message. For each webhook of the source, postie sends that message to the Slack channel of the destination. The screen of the [event](./events.md) shows the result. A signed-in user can create, edit, and delete connections.

## Sub-features

- `connections-needs` leads to a new source or a new destination when there is none.
- `connections-create` creates a connection. Its template starts as a message that works for any webhook.
- `connections-template` refuses a template with a syntax error.
- `connections-deliver` sends a message to Slack for each webhook.
- `connections-fail` shows on the event why Slack did not accept the message.
- `connections-skip` sends nothing when the message is empty.
- `connections-edit` changes the source, the destination, or the template of a connection.
- `connections-delete` deletes a connection and its deliveries after a confirmation.

## How to get to it (user POV)

- Click **Connections** in the navigation. On a phone, click **Menu** first.
- Click **New connection** on **Connections**, or click the name of a connection.
- Click **Delete** on a connection.
- Open an event to see its **Deliveries**.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`. Replace `<SLACK>` below with the `SLACK` that it printed.
- The run never had a source, a destination, or an event.

- **Create.** Start without a source and a destination, create both, try a template with an error, and create a connection with the first template. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/connections" "see:No connections yet" "click:New connection" "see:No sources yet" "shot:connection-no-source" "click:New source" "fill:Name=github" "click:Create source" "see:Created github." "shot:connection-source" "click:Connections" "click:New connection" "see:No destinations yet" "shot:connection-no-destination" "click:New destination" "fill:Name=deploys" "fill:Webhook URL=<SLACK>/services/deploys" "click:Create destination" "see:Created deploys." "click:Connections" "click:New connection" "shot:connection-new" "fill:Template={{ a | | b }}" "click:Create connection" "see:Template is invalid." "shot:connection-error" "visit:/connections/new" "click:Create connection" "see:Created github to deploys." "shot:connection-created"`. Output ends `OK title="Connections · Postie"`.
- **URL.** Save the path of the source's URL for the next commands. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/connection-source.html > tmp/verify/<RUN_ID>/hook`. The file has one line.
- **Deliver.** Send a webhook. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" connection-deliver --json '{"note":"hello"}'`. Stdout is `202`.
- **Delivered.** See the result, then make the next message fail. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/1" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events/1" "see:Delivered" "shot:connection-delivered" "click:Destinations" "click:deploys" "fill:Webhook URL=<SLACK>/status/404" "click:Save" "see:Updated deploys."`. Output ends `OK title="Destinations · Postie"`.
- **Fail.** Send a webhook. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" connection-fail --json '{"note":"hello"}'`. Stdout is `202`.
- **Failed.** See the result, then make the next message empty. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/2" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events/2" "see:Slack answered 404 no_service" "shot:connection-failed" "click:Connections" "click:github to deploys" "fill:Template={% if payload.note == 'release' %}Released{% endif %}" "click:Save" "see:Updated github to deploys."`. Output ends `OK title="Connections · Postie"`.
- **Skip.** Send a webhook. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" connection-skip --json '{"note":"hello"}'`. Stdout is `202`.
- **Skipped, light and dark.** See the result in the list and on the event, at desktop and phone width. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "scheme:light" "visit:/events" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events" "click:Details for event 3" "wait:Skipped" "shot:connection-skipped-row" "size:390x844" "scheme:dark" "visit:/events/3" "see:Skipped" "shot:connection-skipped-phone"`. Output ends `OK title="Event 3 · Postie"`.
- **Slack.** Read what Slack received, and keep it as evidence. Run `tee tmp/verify-evidence/<RUN_ID>/connection-slack.log < tmp/verify/<RUN_ID>/slack.log`. Stdout has two lines. The first is `{"text":"New event from *github*: <http://localhost:<PORT>/events/1|View>"}`, where `<PORT>` is the port of the run. The second is the same for event 2. Event 3 has no line.
- **Stored value.** Read the deliveries from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Delivery.order(:id).pluck(:status, :last_error)'`. Output is `[["delivered", nil], ["failed", "Slack answered 404 no_service"], ["skipped", nil]]`.
- **Delete.** Start to delete the connection, cancel, then delete it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github to deploys" "click:Delete" "see:Delete this connection?" "shot:connection-delete" "click:Cancel" "nosee:Delete this connection?" "click:Delete" "click:Delete connection" "see:Deleted github to deploys." "shot:connection-deleted" "visit:/events/1" "see:No connection sent this event."`. Output ends `OK title="Event 1 · Postie"`.
- **Proof.** Cite `connection-*.png`, `connection-*.status.txt`, `connection-slack.log`, and the output of **Stored value**.

## Gotchas

- `connection-source.html` in the evidence has the secret URL of the source. It stops working when the run stops.
- A job sends the message after postie answers `202`, so the event can show **Pending** for a moment. The screen does not update itself.
- postie tries each delivery once. A failed delivery stays failed.
- The fake Slack logs each message that it receives, even when it answers with an error.
- `click:Delete` opens a dialog. `click:Delete connection` confirms it.
