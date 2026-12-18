# Sources

`/sources` lists the sources of postie. A source stands for one service that sends webhooks, and has a secret URL that receives them. A signed-in user can create, edit, and delete sources, replace their URLs, and have postie check the signature of every webhook. postie keeps the last 200 requests that it refused for 7 days, so that the user can let them in once the secret is right. [Events](./events.md) covers what a URL receives, and [Connections](./connections.md) covers where it goes.

## Sub-features

- `sources-list` links to each source, or says what a source is for when there are none.
- `sources-create` creates a source and leads to it, so that the user can copy its URL.
- `sources-kind` says what sends to a source: GitHub, Stripe, Shopify, an uptime check, or any other service. The first source can leave that to its first webhook.
- `sources-edit` changes the name and the kind of a source.
- `sources-replace-url` gives a source a new URL after a confirmation. The old URL stops working.
- `sources-sample` sends a webhook as the kind of the source sends it, through the same intake.
- `sources-signature` checks the signature of every webhook, with a secret that postie makes or that the user pastes.
- `sources-refused` keeps the last 200 requests that a source refused for 7 days, and shows why it refused them.
- `sources-let-in` makes events of the refused requests that pass with the secret that the source has now.
- `sources-events` shows the latest events of a source. [Events](./events.md) covers it.
- `sources-delete` deletes a source, its connections, its events, and its refused requests after a confirmation.

## How to get to it (user POV)

- Click **Sources** in the navigation. On a phone, click **Menu** first.
- Click **New source** on **Sources**, or click the name of a source.
- Click **Send a sample**, **Edit**, **Delete**, or **Replace URL** on a source.
- Pick a check under **Signature check** on a source, and click **Save**.
- Click the arrow or the time of a request under **Refused requests** on a source, or click **All refused requests**.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.
- The run has no sources.

- **Create and edit.** Open the empty list, try a blank name, create a source, and change its name. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources" "see:No sources yet" "shot:sources-empty" "click:New source" "fill:Name= " "click:Create source" "see:Name can't be blank" "shot:source-error" "fill:Name=gitlab" "click:Create source" "see:Created gitlab." "see:/hooks/" "shot:source-created" "click:Edit" "fill:Name=github" "click:Save" "see:Saved github." "title:github · Postie" "shot:source-renamed"`. Output ends `OK title="github · Postie"`.
- **Replace the URL.** Start to replace the URL, cancel, then replace it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "click:Replace URL" "see:Replace the URL of github?" "shot:source-replace" "click:Cancel" "nosee:Replace the URL of github?" "click:Replace URL" "click:Replace" "see:Replaced the URL of github." "shot:source-replaced"`. Output ends `OK title="github · Postie"`.
- **Old URL.** Send a webhook to the URL that the source had before. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/source-renamed.html)" source-old-url --json '{}'`. Stdout is `404`.
- **New URL.** Send a webhook to the URL that the source has now. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/source-replaced.html)" source-new-url --json '{}'`. Stdout is `202`.
- **First webhook.** Read what the first webhook told postie, and pick another kind. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:Generic webhook" "click:github" "click:Edit" "select:Stripe@What sends to it?" "click:Save" "see:Saved github." "click:Send a sample" "see:Sent a sample." "see:evt_" "shot:source-sample"`. Output ends `OK title="github · Postie"`.
- **Wrong secret.** Turn the check on, and save a secret that is wrong. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "select:Stripe (stripe-signature)@Check each webhook" "click:Save" "see:postie has no secret yet." "shot:source-no-secret" "fill:The endpoint's signing secret=whsec_wrong" "click:Save secret" "see:Saved the secret." "nosee:postie has no secret yet." "click:Send one with a wrong signature" "see:postie answered 401" "see:The signature did not match." "shot:source-wrong-secret"`. Output ends `OK title="github · Postie"`.
- **Refused webhook.** Send a webhook that the sender signs with another secret. Run `at=$(date +%s); body='{"id":"evt_1","object":"event","type":"invoice.paid"}'; signature=$(printf '%s.%s' "$at" "$body" | openssl dgst -sha256 -hmac whsec_right | sed 's/.* //'); .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/source-replaced.html)" source-refused --header "Stripe-Signature: t=$at,v1=$signature" --json "$body"`. Stdout is `401`.
- **Let it in.** Save the right secret, let the request in, and read the event. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "see:2 requests refused in the last 7 days." "see:None of them can come in now." "shot:source-refused" "fill:The endpoint's signing secret=whsec_right" "click:Save secret" "see:1 of 2 can come in now." "shot:source-can-come-in" "click:Let 1 in" "see:Let 1 request in, oldest first." "see:1 request refused in the last 7 days." "shot:source-let-in" "visit:/events/3" "see:then let in and stored at" "see:The signature matched (Stripe)." "shot:source-let-in-event"`. Output ends `OK title="Event 3 · Postie"`.
- **Secrets stay hidden.** Look for the secrets in the pages and in the server log. Run `grep -lE 'whsec_(right|wrong)' tmp/verify-evidence/<RUN_ID>/source-*.html tmp/verify/<RUN_ID>/server.log`. Stdout is empty.
- **Delete.** Start to delete the source, cancel, then delete it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "click:Delete" "see:Delete github?" "shot:source-delete" "click:Cancel" "nosee:Delete github?" "click:Delete" "click:Delete source" "see:Deleted github." "see:No sources yet" "shot:source-deleted"`. Output ends `OK title="Sources · Postie"`.
- **Stored value.** Read the sources, the events, and the refused requests from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Source.count, Event.count, RefusedRequest.count'`. Output is `0` three times.
- **Proof.** Cite `sources-*.png`, `source-*.png`, and `source-*-url.*.txt` in `tmp/verify-evidence/<RUN_ID>/`.

## Gotchas

- `click:Delete` and `click:Replace URL` open a dialog. `click:Delete source` and `click:Replace` confirm it.
- **Secrets stay hidden** finds the secret of a source only when postie shows it. The pages do show a secret that postie made, for a check such as GitHub, because the user has to copy it.
- Stripe refuses an old signature, so send the webhook of **Refused webhook** in the same command that signs it. A refused request waits for up to 7 days, and its age does not count when the user lets it in.
