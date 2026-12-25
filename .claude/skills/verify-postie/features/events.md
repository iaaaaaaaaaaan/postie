# Events

A service sends a webhook by POSTing JSON, form fields, or plain text to the URL of a [source](./sources.md). postie stores each webhook as an event, and signed-in users read the events on [the wire](./wire.md). Each event has a page of its own. Unless the source checks signatures, the URL is the only credential, so neither the URL nor the body reaches a server log. [Arrivals](./arrivals.md) covers forms, plain text, repeats, and the checks that some senders make of the URL.

## Sub-features

- `events-receive` stores the JSON, whatever its content type, and answers `202`.
- `events-refuse` answers any other request with `404`, `405`, `413`, `415`, `400`, or `401` and one sentence, or with `501` to a method that Puma does not know, and stores no event. [Sources](./sources.md) covers the refused requests that a source keeps.
- `events-log` keeps the URL and the JSON out of the server log.
- `events-row` opens the details of an event under its row on the page of its source.
- `events-show` has the name of the event as its title, then what became of it, its payload and its headers, with when postie stored it and answered, in the time zone of the browser. [The wire](./wire.md) drives that.
- `events-large` shows the first 128 KB of a larger payload, and has the whole payload as a download.
- `events-deliveries` shows what became of the messages of an event, or why there is none. One whose connection was deleted may have arrived, so **Send it now…** asks first. [Connections](./connections.md) covers it.
- `events-kept` keeps an event for 90 days, sent or not. Every hour, postie deletes the older ones with their deliveries, and the link to one of them, such as **View** in an old message, says so.
- `events-old-address` leads from `/events`, the address that the list had, to the wire.

## How to get to it (user POV)

- A service requests `POST <URL>/hooks/<token>`. The screen of a source shows its URL under **Webhook URL**.
- Sign in, and click an event on the wire.
- Click **View** in a message in Slack.
- Open a source, and click the arrow or the time of an event.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.
- The run never had a source, a connection, or an event.

- **Source.** Sign in, and create a source. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/" "click:GitHub" "see:Listening for the first webhook" "shot:event-source"`. Output ends `OK title="The wire · Postie"`.
- **URL.** Save the path of the source's URL for the next commands. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/event-source.html | head -1 > tmp/verify/<RUN_ID>/hook`. The file has one line.
- **Receive.** Send JSON. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-accepted --header 'X-GitHub-Event: push' --json '{"note":"a private note"}'`. Stdout is `202`.
- **Receive a form.** Send JSON with the content type of a form, which is the default of curl. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-form --data '{"note":"a private form"}'`. Stdout is `202`.
- **Unknown URL.** Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /hooks/unknown event-unknown --json '{}'`. Stdout is `404`.
- **Not POST.** Open the URL of the source as a browser does. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-get`. Stdout is `405`.
- **Too large.** Send one byte more than 25 MiB. Run `head -c 26214401 /dev/zero | .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-too-large --data-binary @-`. Stdout is `413`.
- **Not JSON.** Send JSON that ends too early. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-not-json --json '{"note":"a private'`. Stdout is `400`.
- **Too much JSON.** Send a number of 5 million digits, then 2 million empty objects. Run `ruby -e 'print "[#{"7" * 5_000_000}]"' | .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-long-number --max-time 5 --header 'Content-Type: application/json' --data-binary @-; ruby -e 'print "[#{"{}," * 2_000_000}{}]"' | .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-many-objects --max-time 5 --header 'Content-Type: application/json' --data-binary @-`. Stdout is `400` twice. `event-long-number.body.txt` says `a number of more than 1,000 digits`, and `event-many-objects.body.txt` says `more than 1,000,000 [ and {`.
- **Another type.** Send XML. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-xml --header 'Content-Type: text/xml' --data '<note>private</note>'`. Stdout is `415`.
- **Log.** Count the lines of the server log that have the URL or the JSON. Run `grep -cE "$(cat tmp/verify/<RUN_ID>/hook)|private" tmp/verify/<RUN_ID>/server.log`. Stdout is `0`.
- **Stored value.** Read the events from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Event.order(:id).pluck(:body)'`. Output is `["{\"note\":\"a private note\"}", "{\"note\":\"a private form\"}"]`.
- **Read.** Open the details of an event under its row on the page of its source, then open the event on its own. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events?source_id=1" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/?source_id=1" "see:a private form" "shot:events" "size:1280x1600" "visit:/sources/1" "see:Latest events" "nosee:x-github-event" "click:Details for event 1" "wait:x-github-event" "see:Nothing takes the events of GitHub yet." "shot:event-row" "visit:/events/1" "see:a private note" "see:POST, no query. Stored at" "shot:event"`. Output ends `OK title="push a private note · Postie"`.
- **Large payload.** Send a million lists, `[[],[],…]`, the most that postie takes and the slowest JSON to lay out, and open the event. Run `ruby -e 'print "[#{"[]," * 999_998}[]]"' | .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-large --data-binary @- && .claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/3" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:Here are the first 128 KB of its" "see:Download" "shot:event-large"`. Stdout starts with `202` and ends `OK title="Event · Postie"`.
- **Kept.** Make event 2 older than postie keeps one, run what postie runs every hour, and open the link to it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/2" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:a private form" "run:DATABASE_URL=\"\$(cat tmp/verify/<RUN_ID>/database_url)\" bin/rails runner 'Event.where(id: 2).update_all(created_at: 91.days.ago); Event.expire'" "reload" "see:postie does not have this event." "see:It keeps an event for 90 days" "shot:event-gone" "click:Back to the wire" "see:a private note" "nosee:a private form"`. Output ends `OK title="The wire · Postie"`.
- **Phone, light and dark.** Open an event at phone width. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "size:390x844" "scheme:light" "visit:/events/1" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:x-github-event" "shot:event-phone-light" "scheme:dark" "shot:event-phone-dark"`. Output ends `OK title="push a private note · Postie"`.
- **Proof.** Cite `event-*.txt`, `event*.png`, and the output of **Log** and **Stored value**. Each `event-*.body.txt` has the sentence that the sender sees.

## Gotchas

- A row loads its event once it is on the screen. So **Read** makes the window tall enough for the row under the other panels of the source.
- `event-source.html` in the evidence has the secret URL. It stops working when the run stops.
- The list on the page of a source does not update itself. The wire and the page of an event do.
- The **Log** recipe covers the log of Rails. Thruster, which only the Docker image runs, has its own log.
- This recipe does not open a row after the session ended, or read events without JavaScript. `bin/rails test:system` covers both.
