# Events

A service sends a webhook by POSTing JSON to the URL of a [source](./sources.md). postie stores each webhook as an event. The URL is the only credential, so neither the URL nor the JSON reaches a server log.

## Sub-features

- `events-receive` stores the JSON, whatever its content type, and answers `202`.
- `events-refuse` answers any other request with `404`, `405`, `413`, or `400` and one sentence, and stores nothing.
- `events-log` keeps the URL and the JSON out of the server log.

## How to get to it (user POV)

- A service requests `POST <URL>/hooks/<token>`. The screen of a source shows its URL under **Webhook URL**.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.
- The run has no sources.

- **Source.** Create a source. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "fill:Name=github" "click:Create source" "see:Created github." "shot:event-source"`. Output ends `OK title="github · Postie"`.
- **URL.** Save the path of the source's URL for the next commands. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/event-source.html > tmp/verify/<RUN_ID>/hook`. The file has one line.
- **Receive.** Send JSON. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-accepted --json '{"note":"a private note"}'`. Stdout is `202`.
- **Receive a form.** Send JSON with the content type of a form, which is the default of curl. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-form --data '{"note":"a private note"}'`. Stdout is `202`.
- **Unknown URL.** Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /hooks/unknown event-unknown --json '{}'`. Stdout is `404`.
- **Not POST.** Open the URL of the source as a browser does. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-get`. Stdout is `405`.
- **Too large.** Send one byte more than 1 MiB. Run `head -c 1048577 /dev/zero | .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-too-large --data-binary @-`. Stdout is `413`.
- **Not JSON.** Send a form, as GitHub does without `application/json`. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" event-not-json --data 'payload=a+private+note'`. Stdout is `400`.
- **Stored value.** Read the events from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Event.pluck(:body)'`. Output is `["{\"note\":\"a private note\"}", "{\"note\":\"a private note\"}"]`.
- **Log.** Count the lines of the server log that have the URL or the JSON. Run `grep -cE "$(cat tmp/verify/<RUN_ID>/hook)|private" tmp/verify/<RUN_ID>/server.log`. Stdout is `0`.
- **Proof.** Cite `event-*.txt` in `tmp/verify-evidence/<RUN_ID>/`. Each `body.txt` has the sentence that the sender sees.

## Gotchas

- `event-source.html` in the evidence has the secret URL. It stops working when the run stops.
- This recipe covers the log of Rails. Thruster, which only the Docker image runs, has its own log.
