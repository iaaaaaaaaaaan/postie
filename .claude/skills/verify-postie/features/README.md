# postie verification map

This directory is the maintained source for verifying postie's user-facing behavior. Read this index before driving the app, then follow the matching feature file as the recipe.

postie is a young Rails 8.1 app. It has users who sign in with a password or with SSO and whom an identity provider, such as Okta or authentik, can provision through SCIM, sources that receive webhooks or watch a URL, the events they receive, connections that send them to chats such as Slack, to mail addresses, to issue trackers, queues and buckets, and to HTTP endpoints, and a development-only component gallery, so the map covers only what exists. Add a feature file in the same commit that adds each new user-facing feature.

## Baseline preconditions

- Launch a private instance with `.claude/skills/verify-postie/bin/verify launch` and note the `RUN_ID`.
- `.claude/skills/verify-postie/bin/verify doctor <RUN_ID>` reports all `ok`.
- The run's database starts with one user, whose `EMAIL` and `PASSWORD` `verify launch` prints.
- Every screen except `/up`, the sign-in page, the forgot-password page, the set-password page, and the component gallery needs a signed-in user. A webhook URL, `/hooks/<token>`, needs none. SCIM, under `/scim/v2`, needs the bearer token in `tmp/verify/<RUN_ID>/scim_token`.
- Never drive an instance this run did not launch. The user's own server is on port 3000.

## Driving conventions

- Start every recipe from a fresh launch unless its preconditions say otherwise.
- Use `verify browse` for anything a user sees, and `verify http` for status codes, headers, and machine endpoints.
- Find elements by visible text, labels, and titles, not CSS paths or position.
- Treat every command as literal. Keep quoted text unchanged.
- A page that shows by itself what came of a click has the notice of it only for a screen reader, so neither `see:` nor a `shot:` has it. Look for what the page shows, such as "Renamed by admin@example.com".
- The navigation names up to three connections in trouble. After a click on a place, wait with `path:` before the click on a row.
- Run `verify stop <RUN_ID>` when done. Evidence in `tmp/verify-evidence/<RUN_ID>/` is kept.

## Proof and skip reporting

- Capture the user action and the resulting state, not only the final screen.
- UI proof is a `shot:` (PNG + HTML) that shows the page identity.
- HTTP proof is the saved status, headers, and body files.
- Mutation proof includes a second, read-only view of the stored value, from a fresh `browse` or a `rails runner` query against the run's own database.
- Record the feature ID and entry point with every artifact.
- Report an unreachable path with the command you tried and the unmet precondition.
- Don't report a skipped entry point as verified through a different path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior. It then has exactly four H2 sections, in this order:

1. `Sub-features`: short IDs, one line per behavior.
2. `How to get to it (user POV)`: every user entry point.
3. `Driving it with verify`: starts with `Preconditions:`, then labeled bullets that pair each user action with an exact command and the observable result.
4. `Gotchas`: traps that can waste or invalidate a verification run.

## Features

- [Arrivals](./arrivals.md) covers what reaches `/hooks/<token>` in another way than one webhook with JSON: form fields, plain text, repeats, and the checks that some senders make of the URL.
- [Changes](./changes.md) covers `/changes`, where signed-in users see who changed what in the setup, and what it was before, and take a change back, also a deletion.
- [Chats and mail](./chats.md) covers the destinations that take a message besides Slack, with their threads and mentions.
- [Component gallery](./component-gallery.md) covers `/components` and `/components/explorer`, the development-only samples of the UI components.
- [Connections](./connections.md) covers `/connections`, where signed-in users decide which webhooks go to which destination, pause that, and bundle bursts, and the messages that arrive there.
- [Deliveries](./deliveries.md) covers what becomes of the messages of a webhook when a destination is down, slow, or flooded, when the server dies while it sends them, or when the event is large.
- [Destinations](./destinations.md) covers `/destinations`, where signed-in users manage the channels, mail addresses and HTTP endpoints that receive messages.
- [HTTP endpoints](./endpoints.md) covers what an HTTP endpoint gets: its signed request, **Send test**, and a transform in JavaScript.
- [Events](./events.md) covers `/hooks/<token>`, where other services send webhooks, and the page of an event.
- [Failures](./failures.md) covers the cards on `/` for what did not get through, the check with one message before the rest goes, letting go, and choosing events to send again.
- [Health check](./health-check.md) covers `/up`, the liveness endpoint that load balancers and Kamal poll.
- [Issues, queues and buckets](./records.md) covers GitHub Issues, Linear, Amazon SQS and S3: the issue that events with one value share, the message and the object, and **Send test** for each.
- [Message history and changed shapes](./message-history.md) covers **History** in the editor of a connection, and the alarm when a source stops sending a field that a message reads.
- [SCIM](./scim.md) covers `/scim/v2/Users`, where Okta, and other SCIM 2.0 clients such as authentik, add users, change their email addresses, and deactivate and reactivate them.
- [Sign-in](./sign-in.md) covers `/session/new`, `/passwords/new`, the password links, and sign-out.
- [Sign-in with SSO](./sso.md) covers **Sign in with SSO**, which signs in through one OpenID Connect provider, and the mock provider that stands in for Okta.
- [Sources](./sources.md) covers `/sources`, where signed-in users manage the services that send webhooks, their URLs, the signature check of their webhooks, the old URLs and secrets that still work, and the requests that postie refused.
- [The wire](./wire.md) covers `/`, the first screen, where an empty postie leads to its first message, signed-in users see whether their webhooks get through, and the navigation.
- [Users](./users.md) covers `/users`, where signed-in users add other users, give them handles, and turn off their access, and `/account`.
- [Watched URLs](./watches.md) covers **Watch a URL**, where signed-in users point postie at a feed or an API that sends no webhooks, and each new item there becomes an event.
