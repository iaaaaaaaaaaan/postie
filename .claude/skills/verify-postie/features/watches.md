# Watched URLs

A service that sends no webhooks can still be a [source](./sources.md). postie looks at a URL of it every few minutes, at a feed (RSS, Atom, or JSON Feed) or at JSON that lists items, and each new item becomes an [event](./events.md) that the connections of the source send on.

## Sub-features

- `watches-preview` shows what is at the URL before anything is saved, or says in words why postie cannot read it.
- `watches-create` saves the URL, how to sign in, and the time between checks. The first check only notes what is there.
- `watches-check` makes an event of each new item, once, at each check. **Check now** checks at once.
- `watches-newest` sends the newest item as one more event, for a person who wants to see one.
- `watches-failing` says on the screen of the source why a URL cannot be read, and checks it less often until it works.
- `watches-edit` changes the URL, the sign-in, or the time. Another URL or path starts again with a first check.
- `watches-crash` loses and repeats no item when the server dies.

## How to get to it (user POV)

- Click **New source** on **Sources**, then **Watch a URL**.
- Click the name of a watched source on **Sources** for its checks, **Check now**, and **Send the newest item**.
- Click **Edit** on a watched source.

## Driving it with verify

Preconditions:

- A web server that stands in for the service, started with `mkdir -p tmp/watched && echo '{"data":{"deploys":[{"id":1,"title":"Deploy 1"}]}}' > tmp/watched/deploys.json && echo '<rss version="2.0"><channel><title>Status</title><item><title>All good</title><link>https://status.example.com/1</link><guid>1</guid></item></channel></rss>' > tmp/watched/feed.xml && (python3 -m http.server 3898 --bind 127.0.0.1 --directory tmp/watched 2> tmp/watched.log & echo $! > tmp/watched.pid)`.
- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`. Replace `<SLACK>` below with the `SLACK` that it printed.
- The run has no sources.

- **Preview and create.** Look at the JSON, name the path that postie offers, and watch it. Then watch the feed. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:New source" "click:Watch a URL" "path:/sources/watches/new" "fill:Name=Deploys" "fill:URL=http://127.0.0.1:3898/deploys.json" "select:Bearer token@Sign in" "fill:Token=demo-token" "fill:Minutes between checks=5" "click:See what is there" "see:There is one at data.deploys." "nosee:demo-token" "shot:watch-path" "fill:Path to the items=data.deploys" "nosee:Watch it" "click:Look again" "see:postie found 1 item." "see:The newest item as an event" "shot:watch-preview" "click:Watch it" "see:Created Deploys." "see:Found 1 item. postie will send only new ones." "toggle:What postie asks" "see:Bearer ••••••••" "nosee:demo-token" "shot:watch-created" "visit:/sources/watches/new" "fill:Name=Status" "fill:URL=http://127.0.0.1:3898/feed.xml" "click:See what is there" "see:All good" "shot:watch-feed" "click:Watch it" "see:Created Status."`.
- **Connection.** The editor says how to get an event of a source that has none. Send the newest item, then connect the source to a channel. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "fill:Name=deploys" "fill:Webhook URL=<SLACK>/services/deploys" "click:Create destination" "see:Created deploys." "visit:/connections/new" "select:Deploys@Source" "wait:postie watches a URL for Deploys." "nosee:Webhook URL" "shot:watch-editor-empty" "visit:/sources" "click:Deploys" "click:Send the newest item" "see:Made an event of the newest item. It is event 1." "see:Deploy 1" "shot:watch-newest" "visit:/connections/new" "select:Deploys@Source" "wait:#1" "shot:watch-editor" "click:Create connection" "see:Created Deploys to deploys."`.
- **New item.** Add an item, and check at once, twice. Run `echo '{"data":{"deploys":[{"id":2,"title":"Deploy 2"},{"id":1,"title":"Deploy 1"}]}}' > tmp/watched/deploys.json; .claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Deploys" "click:Check now" "see:1 new item became an event." "see:Deploy 2" "shot:watch-new-item" "click:Check now" "see:Nothing changed since the last check." "run:sleep 5" "visit:/events/2" "see:Delivered" "shot:watch-event"; grep -c 'Deploy 2' tmp/verify/<RUN_ID>/slack.log`. The last line of stdout is `1`.
- **Next check.** Add an item, and wait for the check that comes by itself, after 5 minutes at most and the minute in which the scheduler runs. Run `echo '{"data":{"deploys":[{"id":3,"title":"Deploy 3"},{"id":2,"title":"Deploy 2"},{"id":1,"title":"Deploy 1"}]}}' > tmp/watched/deploys.json; for i in $(seq 80); do grep -q 'Deploy 3' tmp/verify/<RUN_ID>/slack.log && break; sleep 5; done; grep -c 'Deploy 3' tmp/verify/<RUN_ID>/slack.log`. Stdout is `1`.
- **Crash.** Kill the server, add an item while it is down, and start it again. Run `.claude/skills/verify-postie/bin/verify kill <RUN_ID> > /dev/null; echo '{"data":{"deploys":[{"id":4,"title":"Deploy 4"},{"id":3,"title":"Deploy 3"},{"id":2,"title":"Deploy 2"},{"id":1,"title":"Deploy 1"}]}}' > tmp/watched/deploys.json; .claude/skills/verify-postie/bin/verify start <RUN_ID> > /dev/null; for i in $(seq 80); do grep -q 'Deploy 4' tmp/verify/<RUN_ID>/slack.log && break; sleep 5; done; grep -o 'Deploy [0-9]' tmp/verify/<RUN_ID>/slack.log | sort | uniq -c`. Stdout has Deploy 2, 3, and 4, each with the count `1`.
- **Failing.** Take the file away, then put it back. Run `mv tmp/watched/deploys.json tmp/watched/away.json; .claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Deploys" "click:Check now" "see:postie cannot read this URL." "see:404 Not Found" "see:Cannot read it" "shot:watch-failing" "run:mv tmp/watched/away.json tmp/watched/deploys.json" "click:Check now" "see:Nothing" "nosee:postie cannot read this URL." "shot:watch-works-again"`.
- **Edit.** Change the time, and keep the token. Then look at another URL, which starts again. Run `cp tmp/watched/deploys.json tmp/watched/others.json; .claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Deploys" "click:Edit" "see:Edit source" "nosee:demo-token" "fill:Minutes between checks=60" "click:Save" "see:Saved Deploys." "see:every 60 minutes" "click:Edit" "see:Edit source" "fill:URL=http://127.0.0.1:3898/others.json" "nosee:Save" "click:See what is there" "see:postie found 4 items." "shot:watch-edit" "click:Save" "see:Saved Deploys." "wait:Found 4 items. postie will send only new ones." "shot:watch-edited"`.
- **Reload.** Read the source in another session, on a phone in the dark. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "size:390x1600" "scheme:dark" "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Deploys" "see:every 60 minutes" "see:data.deploys" "toggle:What postie asks" "see:Bearer ••••••••" "shot:watch-reloaded"`.
- **Log.** Count the lines of the server log that have the token or a watched URL. Run `grep -cE 'demo-token|127.0.0.1:3898' tmp/verify/<RUN_ID>/server.log`. Stdout is `0`.
- **Stored value.** Read the events and the watches from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Event.order(:id).map { it.payload["title"] }, Watch.order(:id).pluck(:every, :items_path, :failures)'`. Output is `["Deploy 1", "Deploy 2", "Deploy 3", "Deploy 4"]`, then `[[60, "data.deploys", 0], [15, nil, 0]]`.
- **Stop the stand-in.** Run `kill "$(cat tmp/watched.pid)"` after `verify stop <RUN_ID>`.
- **Proof.** Cite `watch-*.png` and the output of **New item**, **Next check**, **Crash**, **Log**, and **Stored value**.

## Gotchas

- `python3 -m http.server` answers `304` to `If-Modified-Since`, so an unchanged file costs nothing. The header counts in seconds: a file that changes twice in one second can look unchanged until the next change.
- **New source** and **Watch a URL** both have a **Name**. Wait for the path after the click, or `fill:Name` can fill the one on the page that goes.
- The page of an event does not change by itself. Give a job a few seconds before you open it.
- The shortest time between checks is 5 minutes. The scheduler looks every minute for the watches that are due.
- postie does not follow a redirect from another host into a private network, and 127.0.0.1 is one. A URL that a person gives may be there.
- **Send the newest item** sends for real to every connection of the source, and again each time.
