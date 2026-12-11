# Sources

`/sources` lists the sources of postie. A source stands for one service that sends webhooks, and has a secret URL that receives them. A signed-in user can create, rename, and delete sources, and replace their URLs. [Events](./events.md) covers what a URL receives, and [Connections](./connections.md) covers where it goes.

## Sub-features

- `sources-list` links to each source, or says what a source is for when there are none.
- `sources-create` creates a source and leads to it, so that the user can copy its URL.
- `sources-rename` changes the name of a source.
- `sources-replace-url` gives a source a new URL after a confirmation. The old URL stops working.
- `sources-events` shows the latest events of a source. [Events](./events.md) covers it.
- `sources-delete` deletes a source, its connections, and its events after a confirmation.

## How to get to it (user POV)

- Click **Sources** in the navigation. On a phone, click **Menu** first.
- Click **New source** on **Sources**, or click the name of a source.
- Click **Rename**, **Delete**, or **Replace URL** on a source.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.
- The run has no sources.

- **Create and rename.** Open the empty list, try a blank name, create a source, and rename it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources" "see:No sources yet" "shot:sources-empty" "click:New source" "fill:Name= " "click:Create source" "see:Name can't be blank" "shot:source-error" "fill:Name=gitlab" "click:Create source" "see:Created gitlab." "see:/hooks/" "shot:source-created" "click:Rename" "fill:Name=github" "click:Rename" "see:Renamed github." "title:github · Postie" "shot:source-renamed"`. Output ends `OK title="github · Postie"`.
- **Replace the URL.** Start to replace the URL, cancel, then replace it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "click:Replace URL" "see:Replace the URL of github?" "shot:source-replace" "click:Cancel" "nosee:Replace the URL of github?" "click:Replace URL" "click:Replace" "see:Replaced the URL of github." "shot:source-replaced"`. Output ends `OK title="github · Postie"`.
- **Old URL.** Send a webhook to the URL that the source had before. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/source-renamed.html)" source-old-url --json '{}'`. Stdout is `404`.
- **New URL.** Send a webhook to the URL that the source has now. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/source-replaced.html)" source-new-url --json '{}'`. Stdout is `202`.
- **Delete.** Start to delete the source, cancel, then delete it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "click:Delete" "see:Delete github?" "shot:source-delete" "click:Cancel" "nosee:Delete github?" "click:Delete" "click:Delete source" "see:Deleted github." "see:No sources yet" "shot:source-deleted"`. Output ends `OK title="Sources · Postie"`.
- **Stored value.** Read the sources and the events from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Source.count, Event.count'`. Output is `0` twice.
- **Proof.** Cite `sources-*.png`, `source-*.png`, and `source-*-url.*.txt` in `tmp/verify-evidence/<RUN_ID>/`.

## Gotchas

- `click:Delete` and `click:Replace URL` open a dialog. `click:Delete source` and `click:Replace` confirm it.
