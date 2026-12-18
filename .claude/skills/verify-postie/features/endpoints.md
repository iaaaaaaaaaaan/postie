# HTTP endpoints

An HTTP endpoint is a kind of [destination](./destinations.md): any URL that takes a request. postie signs every request with a secret that it made for the endpoint, and can sign in with a bearer token, a user and a password, or a header. The editor of a [connection](./connections.md) shows the request before anything is sent, sends one event as a test, and takes a transform as steps or as JavaScript.

## Sub-features

- `endpoints-create` creates an endpoint and leads to its signing secret. A credential is never shown again, and neither is a user, because some services take a key there.
- `endpoints-replace` replaces the signing secret after a confirmation.
- `endpoints-move` asks for the credential again when the URL leads to another host, port, or scheme, because the saved one goes to no other place. A Matrix room and a bucket do the same, but Amazon is one place.
- `endpoints-request` shows in the editor the method, the URL, the headers with the signature, and the body. Credentials are masked.
- `endpoints-test` sends the open event for real through the transform as it is in the editor, saved or not, and shows the answer in words. It keeps nothing.
- `endpoints-javascript` turns the flow into code, runs the code on the recent events, and saves it.
- `endpoints-pace` sends no more requests a second than a person set, one at a time and oldest first.
- `endpoints-signature` signs each request, so the receiver can check it.

## How to get to it (user POV)

- Click **HTTP endpoint** on **New destination**.
- Click the name of an endpoint on **Destinations** for its signing secret.
- Choose an endpoint under **Destination** in the editor of a connection, then click **Send test** or **JavaScript**.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`. Replace `<SLACK>` below with the `SLACK` that it printed. The fake Slack also stands in for the endpoint.
- The run never had a source, a destination, or an event.

- **Create.** Create an endpoint that wants a bearer token, and a source. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:HTTP endpoint" "fill:Name=Billing API" "fill:Endpoint URL=<SLACK>/hooks" "select:Bearer token@Sign in" "fill:Token=demo-token" "shot:endpoint-new" "click:Create destination" "see:Created Billing API." "see:whsec_" "toggle:How the endpoint checks a request" "see:a retry keeps its id" "nosee:demo-token" "shot:endpoint-created" "visit:/sources/new" "fill:Name=shop" "click:Create source" "see:Created shop." "shot:endpoint-source"`. Output ends `OK title="shop · Postie"`. `endpoint-created.png` shows "Saved. Paste to replace it." in **Token**.
- **Events.** Send two webhooks. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/endpoint-source.html > tmp/verify/<RUN_ID>/hook; for body in '{"order":{"id":42,"items":["Crème brûlée kit"]}}' '{"order":{"id":43,"items":[]}}'; do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" endpoint-event --json "$body"; done`. Stdout has `202` twice.
- **Request and test.** See the request, send it as a test, then write code that skips an order without items and sets a credential of its own. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "size:1440x900" "visit:/connections/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "wait:webhook-signature:" "see:Bearer ••••••••" "shot:endpoint-request" "click:Send test" "wait:Test accepted" "see:The endpoint answered 200 OK." "shot:endpoint-tested" "click:JavaScript" "see:This flow became code." "fill:JavaScript=return body.order.items.length ? { body: body.order, path: '/orders', headers: { 'x-api-key': 'demo-key' } } : null" "wait:1 skip" "see:The code returned null, so postie sends nothing." "see:That was for an earlier version or another event." "shot:endpoint-code" "click:Create connection" "see:Created shop to Billing API."`. Output ends `OK title="Connections · Postie"`.
- **Reload.** The code is still there. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:shop to Billing API" "wait:1 skip" "see:of 64 KB" "shot:endpoint-code-saved"`. `endpoint-code-saved.png` shows the code.
- **Deliver.** Send a webhook. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" endpoint-deliver --json '{"order":{"id":44,"items":["Mug"]}}'`. Stdout is `202`.
- **Delivered.** See the request that went out on the event. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/3" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:Delivered" "toggle:The endpoint answered 200" "see:webhook-signature: v1," "see:x-api-key: ••••••••" "nosee:demo-token" "nosee:demo-key" "shot:endpoint-delivered"`. Output ends `OK title="Event 3 · Postie"`.
- **Key as the user.** Sign in with a key as the user, then save again without it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Billing API" "select:User and password@Sign in" "fill:User=demo-key-as-the-user" "fill:Password=x" "click:Save" "see:Updated Billing API." "click:Billing API" "see:Edit destination" "shot:endpoint-user" "click:Save" "see:Updated Billing API."; grep -c demo-key tmp/verify-evidence/<RUN_ID>/endpoint-user.html; DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Destination.sole.user'`. Stdout ends with `0` and `"demo-key-as-the-user"`. `endpoint-user.png` shows "Saved. Paste to replace it." in **User** and in **Password**.
- **Signature.** Check what the endpoint received, as the endpoint would. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'key = Destination.sole.signing_secret.delete_prefix("whsec_").unpack1("m"); File.foreach("tmp/verify/<RUN_ID>/slack.log") { |line| r = JSON.parse(line); puts [ r["path"], r["id"], r["authorization"], r["body"], r["signature"] == "v1," + [ OpenSSL::HMAC.digest("SHA256", key, r.values_at("id", "timestamp", "body").join(".")) ].pack("m0") ].join(" ") }'`. Stdout has two lines. The first starts with `/hooks postie-test-`, the second is `/hooks/orders postie-1 Bearer demo-token {"id":44,"items":["Mug"]} true`. Both end with `true`.
- **Move.** Try to take the saved credential to another host, then to another path. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Billing API" "fill:Endpoint URL=http://localhost:3999/hooks" "click:Save" "see:must be pasted again, because postie gives the saved one to no other place" "shot:endpoint-move" "fill:Endpoint URL=<SLACK>/hooks/v2" "click:Save" "see:Updated Billing API." "click:Billing API" "see:Edit destination" "fill:Endpoint URL=<SLACK>/hooks" "click:Save" "see:Updated Billing API."`. Output ends `OK title="Destinations · Postie"`. `endpoint-move.png` does not say "Saved" in the field.
- **Replace.** Replace the signing secret. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Billing API" "click:Replace signing secret" "see:The endpoint refuses its requests until it has the new secret too." "shot:endpoint-replace" "click:Replace" "see:Replaced the signing secret of Billing API."`. Run **Signature** again: both lines now end with `false`.
- **Pace.** Let the endpoint take at most 2 requests a second. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Billing API" "fill:Most requests a second=0" "click:Save" "see:must be a whole number from 1 to 1000, or empty for no limit" "shot:endpoint-pace" "fill:Most requests a second=2" "click:Save" "see:Updated Billing API."`. Output ends `OK title="Destinations · Postie"`. Send 6 webhooks and read when they came. Run `for id in $(seq 45 50); do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" endpoint-pace --json "{\"order\":{\"id\":$id,\"items\":[\"Mug\"]}}"; done; sleep 5; tail -6 tmp/verify/<RUN_ID>/slack.log | cut -d, -f1,3`. The orders come in the order of their IDs, at least half a second apart.
- **Log.** Count the lines of the server log that have a secret, also the one in the code. Run `grep -cE 'whsec_|demo-token|demo-key' tmp/verify/<RUN_ID>/server.log`. Stdout is `0`.
- **Proof.** Cite `endpoint-*.png`, `endpoint-*.status.txt`, and the output of **Signature** and **Log**.

## Gotchas

- `endpoint-created.html` in the evidence has the signing secret of the run. It is worth nothing once the run stops.
- The answer to a test says what the fake Slack says: use `<SLACK>/status/404` as the endpoint URL to see a refusal in words.
- **Send test** sends for real, also from a connection that is not saved.
- Below 900px the editor shows one pane at a time. **Send test** switches to **Output**.
