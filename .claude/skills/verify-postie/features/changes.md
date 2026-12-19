# Changes

`/changes` lists every change of a connection, a destination, a source or a user: who made it, when, and what it was before. **Undo** takes a change back, under the rules that hold now, and is a change of its own. Where there is no undo, the line says why. A deletion waits for 30 seconds, and **Undo** on its row stops it. Of a secret, the log says only that it changed.

## Sub-features

- `changes-list` shows the changes, newest first, with the old and the new value of each thing that is no secret.
- `changes-filter` shows the changes by one person or program, of one kind of thing, or of one thing with all that it touches.
- `changes-newest` shows the last change on each row of **Connections**, **Destinations**, **Sources** and **Users**, on the page of a source and on **Edit destination**.
- `changes-undo` puts the old state back, or says why it does not.
- `changes-delete` counts down on the row of what is about to go. It works as before until then.
- `changes-program` names Okta, another SCIM client, or postie, when no person made the change.

## How to get to it (user POV)

- Click **Changes** on **Connections**, **Destinations**, **Sources** or **Users**. The list then shows that kind.
- Click the line with the last change on a row. The list then shows that thing.
- Click **Undo** on a line of the list, or on a row that is about to go.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com`, `PASSWORD=postie-development`, and `SLACK`.
- The run has no source and no destination.

- **Make changes.** Add a source and an HTTP endpoint, connect them, and change both. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources" "click:New source" "fill:Name=github" "select:GitHub@What sends to it" "click:Create source" "see:Created github." "visit:/destinations/new?kind=http" "fill:Name=orders" "fill:Endpoint URL=<SLACK>/orders" "click:Create destination" "see:Created orders." "visit:/connections/new" "click:Create connection" "see:Created github to orders." "visit:/sources" "click:github" "click:Edit" "fill:Name=GitHub main" "click:Save" "see:Renamed by admin@example.com" "shot:changes-source" "visit:/destinations" "click:orders" "select:Bearer token@Sign in" "fill:Token=a-secret-token" "click:Save" "see:Updated orders." "see:Setup changed by admin@example.com" "shot:changes-rows"`. Output ends `OK title="Destinations · Postie"`.
- **Read and filter.** Open the list in a new browser. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources" "click:Changes" "title:Changes · Postie" "see:renamed GitHub main" "nosee:added the destination" "select:Anywhere@Where" "see:added the destination orders" "see:Bearer token" "nosee:a-secret-token" "shot:changes-list" "select:postie@Who" "see:added the user admin@example.com" "nosee:renamed" "shot:changes-filtered"`. `changes-list.png` shows `Name: github → GitHub main`, and `Token: none → saved`.
- **Undo.** Take both changes back, then look again in a new browser. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/changes" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "title:Changes · Postie" "click:Undo: admin@example.com renamed GitHub main" "see:Undid" "click:Undo: admin@example.com changed the setup of orders" "see:on orders." "shot:changes-undone" "visit:/sources" "see:github" "nosee:GitHub main" "shot:changes-source-back"`, then `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:orders" "see:No sign-in" "shot:changes-destination-back"`. Both end `OK`.
- **Take a deletion back.** Delete the source, and stop it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources" "click:github" "click:Delete" "shot:changes-delete" "click:Delete source" "see:github is deleted in" "see:with 1 connection." "shot:changes-going" "visit:/connections" "see:github is about to be deleted by admin@example.com" "visit:/sources" "click:Undo: admin@example.com deleted the source github" "see:github stays, and lost nothing." "run:sleep 35" "visit:/connections" "see:github to orders" "nosee:about to be deleted" "shot:changes-stays"`. Output ends `OK title="Connections · Postie"`.
- **Let a deletion happen.** Delete the source again, and wait. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources" "click:github" "click:Delete" "click:Delete source" "see:github is deleted in" "run:sleep 25" "wait:No sources yet" "click:Changes" "see:Connections github to orders" "see:No undo: Its events and connections went with it." "shot:changes-deleted"`. Output ends `OK title="Changes · Postie"`. The list of sources shows by itself that the source is gone.
- **Okta.** Change a user as Okta does. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /scim/v2/Users changes-okta -X POST -A "Okta SCIM Client 1.0.0" -H "Authorization: Bearer $(cat tmp/verify/<RUN_ID>/scim_token)" -H "Content-Type: application/scim+json" -d '{"userName":"mina@example.com"}'`, then `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/users" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/users" "see:Added by Okta" "shot:changes-okta"`. `changes-okta.status.txt` says `201`.
- **Phone, light and dark.** Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "size:390x844" "scheme:light" "visit:/changes" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "title:Changes · Postie" "shot:changes-phone-light" "scheme:dark" "shot:changes-phone-dark"`. Output ends `OK title="Changes · Postie"`.
- **Stored value.** Read the log from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'puts Change.order(:id).map { [ it.actor_name, it.did, it.subject_name ].join(" ") }; puts Change.all.map { it.aspects.to_json }.join.include?("a-secret-token")'`. It lists every change of the steps before, and the last line is `false`.
- **Proof.** Cite `changes-*.png` in `tmp/verify-evidence/<RUN_ID>/`.

## Gotchas

- Each **Undo** names its change for screen readers, so write the whole name, such as `click:Undo: admin@example.com renamed GitHub main`. `click:Undo` alone matches several buttons.
- `path:` compares the query too, and the list has its filter there. Use `title:Changes · Postie`.
- A deletion needs the worker of the run. When the worker is down, the row says **any moment now** until it is back.
- The first user of a run is a change by postie.
