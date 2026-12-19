# Events

A service sends a webhook by POSTing JSON, form fields, or plain text to the URL of a [source](./sources.md). postie stores each webhook as an event, and signed-in users read the events at `/events`, the first screen. Unless the source checks signatures, the URL is the only credential, so neither the URL nor the body reaches a server log. [Arrivals](./arrivals.md) covers forms, plain text, repeats, and the checks that some senders make of the URL.

## Sub-features

- `events-receive` stores the JSON, whatever its content type, and answers `202`.
- `events-refuse` answers any other request with `404`, `405`, `413`, `415`, `400`, or `401` and one sentence, and stores no event. [Sources](./sources.md) covers the refused requests that a source keeps.
- `events-log` keeps the URL and the JSON out of the server log.
- `events-list` lists the events, newest first, 50 on a page, with the start of each payload.
- `events-row` opens the details of an event under its row.
- `events-show` shows the payload and the headers of one event, when postie stored it, and when postie answered.
- `events-deliveries` shows what became of the messages of an event. [Connections](./connections.md) covers it.
- `events-filter` shows the events of one source.
- `events-empty` leads to a new source, or to the sources, when there are no events.

## How to get to it (user POV)

- A service requests `POST <URL>/hooks/<token>`. The screen of a source shows its URL under **Webhook URL**.
- Sign in. The first screen is **Events**. Or click **Events** in the navigation. On a phone, click **Menu** first.
- Click the arrow or the time of an event.
- Choose a source in the menu on **Events**, or click **All events** on a source.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.
- The run never had a source, a connection, or an event.

- **No events.** Sign in, and create a source from the empty list. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events" "see:No events yet" "shot:events-empty" "click:New source" "fill:Name=github" "click:Create source" "see:Created github." "see:No events yet" "shot:event-source" "click:Events" "click:Open sources" "path:/sources"`. Output ends `OK title="Sources · Postie"`.
- **URL.** Save the path of the source's URL for the next commands. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/event-source.html > tmp/verify/<RUN_ID>/hook`. The file has one line.
- **Receive.** Send JSON. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-accepted --header 'X-GitHub-Event: push' --json '{"note":"a private note"}'`. Stdout is `202`.
- **Receive a form.** Send JSON with the content type of a form, which is the default of curl. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-form --data '{"note":"a private form"}'`. Stdout is `202`.
- **Unknown URL.** Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /hooks/unknown event-unknown --json '{}'`. Stdout is `404`.
- **Not POST.** Open the URL of the source as a browser does. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-get`. Stdout is `405`.
- **Too large.** Send one byte more than 10 MiB. Run `head -c 10485761 /dev/zero | .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-too-large --data-binary @-`. Stdout is `413`.
- **Not JSON.** Send JSON that ends too early. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-not-json --json '{"note":"a private'`. Stdout is `400`.
- **Another type.** Send XML. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-xml --header 'Content-Type: text/xml' --data '<note>private</note>'`. Stdout is `415`.
- **Log.** Count the lines of the server log that have the URL or the JSON. Run `grep -cE "$(cat tmp/verify/<RUN_ID>/hook)|private" tmp/verify/<RUN_ID>/server.log`. Stdout is `0`.
- **Stored value.** Read the events from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Event.order(:id).pluck(:body)'`. Output is `["{\"note\":\"a private note\"}", "{\"note\":\"a private form\"}"]`.
- **Read.** Open the details of an event under its row, leave them for the source, and open the event on its own. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events" "see:a private form" "nosee:x-github-event" "shot:events" "click:Details for event 1" "wait:x-github-event" "see:No connection sent this event." "shot:event-row" "click:github" "title:github · Postie" "see:Latest events" "shot:event-source-latest" "visit:/events/1" "see:a private note" "see:POST, no query. Stored at" "see:, then answered 202 at" "shot:event"`. Output ends `OK title="Event 1 · Postie"`.
- **Many events.** Send 51 more events. Run `for number in $(seq 51); do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-many --json "{\"number\":$number}"; done`. Stdout is `202` 51 times.
- **Pages and filter.** Go to the next page, filter by source, and go to the next page again. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:1 to 50 of 53 events" "click:Next" "see:51 to 53 of 53 events" "shot:events-next" "toggle:All sources" "shot:events-menu" "click:github" "see:1 to 50 of 53 events" "nosee:All sources" "click:Next" "see:51 to 53 of 53 events" "nosee:All sources" "shot:events-filtered"`. Output ends `OK title="Events · Postie"`.
- **Phone, light and dark.** Open the list and a row at phone width. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "size:390x844" "scheme:light" "visit:/events?page=2" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:51 to 53 of 53 events" "shot:events-phone-light" "click:Details for event 1" "wait:x-github-event" "scheme:dark" "shot:events-phone-dark"`. Output ends `OK title="Events · Postie"`.
- **Proof.** Cite `event-*.txt`, `event*.png`, and the output of **Log** and **Stored value**. Each `event-*.body.txt` has the sentence that the sender sees.

## Gotchas

- `event-source.html` in the evidence has the secret URL. It stops working when the run stops.
- The list does not update itself. Reload it to see a new event.
- The **Log** recipe covers the log of Rails. Thruster, which only the Docker image runs, has its own log.
- This recipe does not open a row after the session ended, or read events without JavaScript. `bin/rails test:system` covers both.
