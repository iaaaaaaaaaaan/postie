# The wire

`/` is the first screen. Above, one strip for each of the first six connections says how it does: **Failing**, **Retrying**, **Healthy** or **Quiet**, or why it holds what came: **Paused**, **Waiting** or **Catching up**, with the last hour in twelve bars of 5 minutes. Below, each event is one line: what it was, where it came from, and what became of it. The page updates itself. The navigation is beside it, as on every screen, and says what happens in each place.

## Sub-features

- `wire-first-run` asks for the name of a source, and then shows its URL until the first event comes.
- `wire-strips` has a strip for each of six connections, those that need a person first, with the last answer of those, then those that hold something, with how much and why, and a link to the rest.
- `wire-lines` lists the events, newest first, 50 at a time. A line says when its event is a repeat, or came by an old URL or secret, why a delivery waits, and when it went out in one message with others.
- `wire-live` adds events and changes their statuses without a reload. The line that a person points at, has focused, or reads further down stays where it is.
- `wire-refused` says for each source how many requests postie refused in the last 7 days, why it refused the newest, and how many can come in now.
- `wire-filters` leaves the events of one source, those that need attention, those of a time, and those with some text. They work together.
- `wire-older` adds older events under the others, and from 200 on shows them on a page of their own.
- `wire-navigation` leads to every place, with the count of failed deliveries on top. It is 240 px wide from 1280 px, 80 px below that, and a bar at the bottom below 768 px.

## How to get to it (user POV)

- Sign in. Or click **The wire** in the navigation, which is **Wire** on a narrow screen.
- Click the count of trouble above the navigation to see only what needs attention.
- On an event, click **Back to the wire**, or go back in the browser. Both lead to the place that you left.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com`, `PASSWORD=postie-development` and `SLACK=<URL>`.
- The run never had a source, a connection, or an event.

- **First run.** Name a source on the wire, and see its URL there. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/" "see:Name a source to get its URL" "shot:wire-first" "fill:What will send you webhooks?=github" "click:Get a URL" "see:Created github." "click:The wire" "see:Send a webhook here" "shot:wire-first-event"`. Output ends `OK title="The wire · Postie"`.
- **Connect.** Connect the source to a channel that takes messages. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "fill:Name=deploys" "fill:Webhook URL=<SLACK>/services/deploys" "click:Create destination" "see:Created deploys." "visit:/connections/new" "see:On webhook" "click:Create connection" "see:Created github to deploys."`. Output ends `OK title="Connections · Postie"`.
- **Live.** Save the URL of the source, and open the wire. While it is open, send a webhook. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/wire-first-event.html | head -1 > tmp/verify/<RUN_ID>/hook`, then `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:Send a webhook here" "run:.claude/skills/verify-postie/bin/verify http <RUN_ID> \"\$(cat tmp/verify/<RUN_ID>/hook)\" wire-hook --header 'X-GitHub-Event: pull_request' --json '{\"action\":\"opened\",\"pull_request\":{\"title\":\"Add the wire\"}}'" "wait:pull_request · opened" "wait:Delivered" "see:Healthy" "shot:wire-live"`. Output ends `OK title="The wire · Postie"`, without a second `visit:`.
- **Trouble.** Make the next message fail, and follow the count above the navigation to it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:deploys" "fill:Webhook URL=<SLACK>/status/404" "click:Save" "see:Updated deploys." "click:The wire" "run:.claude/skills/verify-postie/bin/verify http <RUN_ID> \"\$(cat tmp/verify/<RUN_ID>/hook)\" wire-hook --json '{\"type\":\"invoice.paid\"}'" "wait:Failing" "see:404 no_service" "click:Show them" "nosee:pull_request · opened" "see:invoice.paid" "shot:wire-trouble" "click:invoice.paid" "see:Slack answered 404" "shot:wire-event" "click:Back to the wire" "nosee:pull_request · opened"`. Output ends `OK title="The wire · Postie"`.
- **Refused.** While the wire is open, send JSON that ends too early, and follow the sentence about it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:invoice.paid" "nosee:refused" "run:.claude/skills/verify-postie/bin/verify http <RUN_ID> \"\$(cat tmp/verify/<RUN_ID>/hook)\" wire-refused --json '{\"type\":\"invoice'" "wait:1 request refused" "see:The body is not JSON in UTF-8." "shot:wire-refused" "click:See the requests" "see:Refused requests" "title:github · Postie"`. Output ends `OK title="github · Postie"`.
- **Find.** Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/?find=add+the" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:Add the wire" "nosee:invoice.paid" "shot:wire-find" "visit:/?find=nothing+like+it" "see:No event here has" "click:Clear the search" "see:invoice.paid"`. Output ends `OK title="The wire · Postie"`.
- **Filters.** Type a search and choose a source at once, then look at what needs attention. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "fill:Find in events=invoice" "choose:github" "nosee:pull_request · opened" "path:/?source_id=1&find=invoice&range=" "fill:Find in events=" "wait:pull_request · opened" "check:Needs attention" "nosee:pull_request · opened" "see:invoice.paid" "shot:wire-filters"`. Output ends `OK title="The wire · Postie"`.
- **Widths, light and dark.** Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "size:390x844" "scheme:light" "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:Failing" "shot:wire-phone-light" "scheme:dark" "shot:wire-phone-dark" "size:1024x900" "shot:wire-narrow-dark" "size:1440x900" "shot:wire-wide-dark" "scheme:light" "shot:wire-wide-light"`. Output ends `OK title="The wire · Postie"`. The navigation is at the bottom on the first two images, and at the left on the others.
- **Proof.** Cite `wire-*.png`.

## Gotchas

- A mouse that moved over the lines in the last 30 s holds its line, so the page scrolls by itself when events arrive. Move it away for an image of the top of the page.
- `wire-first-event.html` in the evidence has the secret URL. It stops working when the run stops.
- The wire counts up to 1,000 events of a source, and then says `1,000+`.
- Find reads the newest 5,000 events that the other filters leave, and payloads up to 64 KB. When older events are left, **Show older events** goes on from there.
- A failed delivery counts as trouble until it arrived or somebody let go of it. [Failures](./failures.md) covers both.
