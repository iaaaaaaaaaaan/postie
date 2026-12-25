# Sources

`/sources` lists the sources of postie. A source stands for one service that sends webhooks, and has a secret URL that receives them. A signed-in user can create, edit, and delete sources, replace their URLs, and have postie check the signature of every webhook. An old URL or secret can work on while the sender moves to the new one. postie keeps the last 200 requests that it refused for 7 days, so that the user can let them in once the secret is right. [Events](./events.md) and [Arrivals](./arrivals.md) cover what a URL receives, and [Connections](./connections.md) covers where it goes.

## Sub-features

- `sources-list` links to each source, or says what a source is for when there are none.
- `sources-create` creates a source and leads to it, so that the user can copy its URL. Until the first event, [the wire](./wire.md) shows that URL instead.
- `sources-kind` says what sends to a source: GitHub, Stripe, Shopify, Trello, Dropbox, Meta, Asana, Amazon SNS, Twilio, an uptime check, or any other service. The first source can leave that to its first webhook.
- `sources-edit` changes the name and the kind of a source. Before its first event, [the wire](./wire.md) changes the kind too. As after each change of a source, the line below the title says what changed, when, and who did it, and no green notice says it again.
- `sources-page` shows the URL to copy, then what needs a person, the five latest events as [the wire](./wire.md) has them, and the signature check, the old URLs and the refused requests. It reads itself again when something comes in. One button is filled: what to press now.
- `sources-replace-url` gives a source a new URL after a confirmation. The old URL works for an hour, a day, or a week more, or stops now.
- `sources-sample` sends a webhook as the kind of the source sends it, through the same intake.
- `sources-signature` checks the signature of every webhook, with a secret that postie makes or that the user pastes. The secret that postie made stands before the events until the sender signs with it.
- `sources-old` shows how long an old URL or secret works, how many events came by it, and whether it is still used. A person can stop it early.
- `sources-refused` keeps the last 200 requests that a source refused for 7 days, and shows why it refused them.
- `sources-let-in` makes events of the refused requests that pass with the secret that the source has now.
- `sources-delete` deletes a source, its connections, its events, and its refused requests after a confirmation.

## How to get to it (user POV)

- Click **Sources** in the navigation. On a phone, the navigation is the bar at the bottom.
- Click **New source** on **Sources**, or click the name of a source.
- Click **Copy**, **Replace URL**, **Send a sample**, **Edit**, or **Delete** on a source. On a phone, the last three are behind the dots beside the title.
- Click the dots beside an old URL or secret on a source, and then **Stop it now**.
- Click **Change** at **Signature check** on a source, pick a check, and click **Save**.
- Click **See it** or **See all** at **Refused requests** on a source.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.
- The run has no sources.

- **Create and edit.** Open the empty list, try a blank name, create a source, and change its name. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources" "see:No sources yet" "shot:sources-empty" "click:New source" "fill:Name= " "click:Create source" "see:Name can't be blank" "shot:source-error" "fill:Name=gitlab" "click:Create source" "see:Listening for the first webhook" "see:/hooks/" "shot:source-created" "click:Name, signature check and more" "click:Edit" "fill:Name=github" "click:Save" "see:Renamed" "see:by admin@example.com" "title:github · Postie" "shot:source-renamed"`. Output ends `OK title="github · Postie"`.
- **Replace the URL.** Start to replace the URL, cancel, then replace it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "click:Replace URL" "see:Replace the URL of github?" "shot:source-replace" "click:Cancel" "nosee:Replace the URL of github?" "click:Replace URL" "click:Replace" "see:URL replaced" "see:Nothing came by it yet." "shot:source-replaced"`. Output ends `OK title="github · Postie"`.
- **Old URL.** Send a webhook to the URL that the source had before. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/source-renamed.html)" source-old-url --json '{}'`. Stdout is `202`.
- **New URL.** Send a webhook to the URL that the source has now. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/source-replaced.html)" source-new-url --json '{}'`. Stdout is `202`.
- **Stop the old URL.** Read that the old URL is still used, and stop it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "see:1 event came by it" "see:Still used" "shot:source-old-url-used" "toggle:More for the old URL" "click:Stop it now" "see:Stop the old URL now?" "shot:source-stop" "click:Stop it" "see:Old URL stopped" "nosee:Works until" "visit:/events/1" "see:It came by a URL that was replaced, while that one still worked." "shot:source-old-url-event"`. Output ends `OK title="Event · Postie"`.
- **Stopped URL.** Send a webhook to the old URL again. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/source-renamed.html)" source-stopped-url --json '{}'`. Stdout is `404`.
- **First webhook.** Read what the first webhook told postie, and pick another kind. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:Generic webhook" "click:github" "click:Edit" "select:Stripe@What sends to it?" "click:Save" "see:Kind changed" "click:Send a sample" "see:Sent a sample." "see:payment_intent.succeeded" "shot:source-sample"`. Output ends `OK title="github · Postie"`.
- **Wrong secret.** Turn the check on, and save a secret that is wrong. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "toggle:Change" "select:Stripe@Check each webhook" "click:Save" "see:Needs a secret" "shot:source-no-secret" "fill:The endpoint's signing secret=whsec_wrong" "click:Save secret" "see:Signing secret saved" "nosee:Needs a secret" "toggle:Change" "click:Send one with a wrong signature" "see:postie answered 401" "see:The signature did not match." "shot:source-wrong-secret"`. Output ends `OK title="github · Postie"`.
- **Refused webhook.** Send a webhook that the sender signs with another secret. Run `at=$(date +%s); body='{"id":"evt_1","object":"event","type":"invoice.paid"}'; signature=$(printf '%s.%s' "$at" "$body" | openssl dgst -sha256 -hmac whsec_right | sed 's/.* //'); .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/source-replaced.html)" source-refused --header "Stripe-Signature: t=$at,v1=$signature" --json "$body"`. Stdout is `401`.
- **Let it in.** Save the right secret, let the request in, and read the event. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "see:2 in the last 7 days" "see:None of them can come in now." "shot:source-refused" "toggle:Change" "fill:The endpoint's signing secret=whsec_right" "click:Save secret" "see:Signing secret replaced" "see:1 of 2 can come in now." "shot:source-can-come-in" "click:Let 1 in" "see:Let 1 request in, oldest first." "see:1 in the last 7 days" "shot:source-let-in" "visit:/events/4" "see:then let in and stored at" "see:The signature matched (Stripe)." "shot:source-let-in-event"`. Output ends `OK title="invoice.paid evt_1 · Postie"`.
- **Old secret.** Send a webhook that the sender still signs with the secret from before. Run `at=$(date +%s); body='{"id":"evt_2","object":"event","type":"invoice.paid"}'; signature=$(printf '%s.%s' "$at" "$body" | openssl dgst -sha256 -hmac whsec_wrong | sed 's/.* //'); .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/source-replaced.html)" source-old-secret --header "Stripe-Signature: t=$at,v1=$signature" --json "$body"`. Stdout is `202`.
- **Stop the old secret.** Read what still uses the old secret, and stop it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources" "visit:/events/5" "see:made with a secret that was replaced" "click:github" "see:Old secret" "see:1 event came by it" "shot:source-old-secret-used" "toggle:More for the old secret" "click:Stop it now" "see:Stop the old secret now?" "click:Stop it" "see:Old secret stopped" "nosee:Works until" "shot:source-old-secret-stopped"`. Output ends `OK title="github · Postie"`.
- **Secrets stay hidden.** Look for the secrets in the pages and in the server log. Run `grep -lE 'whsec_(right|wrong)' tmp/verify-evidence/<RUN_ID>/source-*.html tmp/verify/<RUN_ID>/server.log`. Stdout is empty.
- **Delete.** Start to delete the source, cancel, then delete it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:github" "title:github · Postie" "click:Delete" "see:Delete github?" "shot:source-delete" "click:Cancel" "nosee:Delete github?" "click:Delete" "click:Delete source" "see:Deleting github." "see:Until then it works as before." "run:sleep 25" "wait:No sources yet" "shot:source-deleted"`. Output ends `OK title="Sources · Postie"`. The source is there for 30 seconds more, and the list then shows by itself that it is gone. [Changes](./changes.md) covers how to take it back.
- **Stored value.** Read the sources, the events, the refused requests, and the old URLs and secrets from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Source.count, Event.count, RefusedRequest.count, RetiredCredential.count'`. Output is `0` four times.
- **Proof.** Cite `sources-*.png`, `source-*.png`, and `source-*-url.*.txt` in `tmp/verify-evidence/<RUN_ID>/`.

## Gotchas

- `click:Delete`, `click:Replace URL`, and `click:Stop it now` open a dialog. `click:Delete source`, `click:Replace`, and `click:Stop it` confirm it.
- postie takes 10 sign-ins in 3 minutes, and each `verify browse` signs in again. When a page says **Try again later.**, wait for 3 minutes.
- **Secrets stay hidden** finds the secret of a source only when postie shows it. The pages do show a secret that postie made, for a check such as GitHub, because the user has to copy it.
- Stripe refuses an old signature, so send the webhook of **Refused webhook** in the same command that signs it. A refused request waits for up to 7 days, and its age does not count when the user lets it in.
