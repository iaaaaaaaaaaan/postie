# Sources

`/sources` lists the sources of postie. A source stands for one service that sends webhooks. A signed-in user can create, rename, and delete sources.

## Sub-features

- `sources-list` links to each source, or says what a source is for when there are none.
- `sources-create` creates a source and leads to it.
- `sources-rename` changes the name of a source.
- `sources-delete` deletes a source after a confirmation.

## How to get to it (user POV)

- Click **Sources** in the navigation. On a phone, click **Menu** first.
- Click **New source** on **Sources**, or click the name of a source.
- Click **Rename** or **Delete** on a source.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.
- The run has no sources.

- **Create and rename.** Open the empty list, try a blank name, create a source, and rename it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources" "see:No sources yet" "shot:sources-empty" "click:New source" "fill:Name= " "click:Create source" "see:Name can't be blank" "shot:source-error" "fill:Name=gitlab" "click:Create source" "see:Created gitlab." "shot:source-created" "click:Rename" "fill:Name=github" "click:Rename" "see:Renamed github." "title:github · Postie" "shot:source-renamed"`. Output ends `OK title="github · Postie"`.
- **Delete.** Start to delete the source, cancel, then delete it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "click:Delete" "see:Delete github?" "shot:source-delete" "click:Cancel" "nosee:Delete github?" "click:Delete" "click:Delete source" "see:Deleted github." "see:No sources yet" "shot:source-deleted"`. Output ends `OK title="Sources · Postie"`.
- **Stored value.** Read the sources from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Source.pluck(:name)'`. Output is `[]`.
- **Proof.** Cite `sources-*.png` and `source-*.png` in `tmp/verify-evidence/<RUN_ID>/`.

## Gotchas

- The dialog closes with **Cancel** or **Close**. The button that deletes is **Delete source**, because `click:Delete` opens the dialog.
