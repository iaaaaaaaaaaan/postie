# Destinations

`/destinations` lists the destinations of postie. A destination is of a kind. Slack stands for one channel, and holds the URL of its incoming webhook. [Chats and mail](./chats.md) covers the other kinds that take a message, [Issues, queues and buckets](./records.md) the kinds that keep what an event becomes, and [HTTP endpoints](./endpoints.md) the kind that takes a request. A signed-in user can create, edit, and delete destinations. [Connections](./connections.md) covers what postie sends to them.

## Sub-features

- `destinations-list` links to each destination. When there are none, it asks where postie should send, with a button for each kind.
- `destinations-create` creates a destination. In a first run it leads on to what is still missing, as [the wire](./wire.md) does. Later too, a first destination leads on to the first connection when there is a source.
- `destinations-kind` is the first field of a new destination, **Where it sends**. Another kind brings its own fields, and leaves a name that was typed. A hint has two lines at most, and a link to a guide below them, and what else there is to know opens below that.
- `destinations-once` makes a destination once, however often **Create destination** is pressed. The second press leads on as the first one did. One with another kind, another name or another value in any field is another destination.
- `destinations-refuse` refuses, for a Slack channel, a URL that does not belong to Slack.
- `destinations-edit` has the name of a destination as its title, with its kind and its last change below, and changes its name or its URL. **Delete** is beside **Save**. The URL of a Slack webhook is a secret, so the field only says that one is saved.
- `destinations-delete` deletes a destination and its connections after a confirmation.
- `destinations-secret` keeps the URL encrypted in the database and out of the server log.

## How to get to it (user POV)

- Click **Destinations** in the navigation. On a phone, click **Targets** in the bar at the bottom.
- Click **New destination** on **Destinations**, or click the name of a destination.
- Click **New destination** on **Connections** when there is a source and no destination.
- Click **Delete** on a destination.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.
- The run has no destinations.

- **Create and edit.** Open the empty list, try the URL of another site, create a destination, and rename it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/destinations" "see:Where should postie send?" "shot:destinations-empty" "click:Slack" "fill:Name=alerts" "fill:Webhook URL=https://example.com/services/secret" "click:Create destination" "see:Webhook URL must start with https://hooks.slack.com/" "shot:destination-error" "fill:Webhook URL=https://hooks.slack.com/services/secret" "click:Create destination" "see:Created alerts." "shot:destination-created" "click:Destinations" "click:alerts" "shot:destination-edit" "fill:Name=deploys" "click:Save" "see:Updated deploys." "shot:destination-updated"`. Output ends `OK title="Destinations · Postie"`. `destination-edit.png` shows an empty **Webhook URL** with "Saved. Paste to replace it.", and **Save** keeps the URL.
- **Log.** Count the lines of the server log that have a URL. Run `grep -cE 'hooks.slack.com|services/secret' tmp/verify/<RUN_ID>/server.log`. Stdout is `0`.
- **Stored value.** Read the destination from the database of the run, as postie reads it and as it is stored. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'puts Destination.sole.webhook_url, Destination.connection.select_value("SELECT config FROM destinations")'`. The first line of the output is `https://hooks.slack.com/services/secret`. The second line does not have the URL.
- **Delete.** Start to delete the destination, cancel, then delete it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:deploys" "title:deploys · Postie" "click:Delete" "see:Delete deploys?" "shot:destination-delete" "click:Cancel" "nosee:Delete deploys?" "click:Delete" "click:Delete destination" "see:Deleting deploys." "see:Until then it works as before." "run:sleep 25" "wait:Where should postie send?" "see:Earlier ones are in Changes." "shot:destination-deleted"`. Output ends `OK title="Destinations · Postie"`. The destination is there for 30 seconds more, and the list then shows by itself that it is gone. [Changes](./changes.md) covers how to take it back.
- **Proof.** Cite `destinations-empty.png`, `destination-*.png`, and the output of **Log** and **Stored value**.

## Gotchas

- `click:Delete` opens a dialog. `click:Delete destination` confirms it.
- The browser refuses text that is not a URL at all, so `destinations-refuse` needs a URL such as `https://example.com/`.
- A run also accepts the URL of its fake Slack, which starts with `http://127.0.0.1:`. Production does not. `bin/rails test` covers that.
- `https://hooks.slack.com/services/secret` is on the real host of Slack. Never connect a source to that destination, because postie would then post to it.
