# Issues, queues and buckets

A [destination](./destinations.md) can be a repository in GitHub Issues, a team in Linear, an Amazon SQS queue, or a bucket of Amazon S3 or of a store that speaks its API. Each event becomes an issue, a message or an object. Events that share a value, such as the number of a dispute, go to one issue: the first one opens it, later ones comment on it, and one whose state is `closed` closes it. A retry makes nothing twice in a tracker or a bucket.

## Sub-features

- `records-setup` creates a destination of each kind, says the least rights that its token or key needs, and refuses a repository, a team key, a URL or a key that cannot be one.
- `records-issue` shows the issue before anything goes out, and whether the event opens it, comments on it or closes it.
- `records-test` sends a test that opens a real issue, which the next event with the same value comments on.
- `records-labels` gives a new issue in GitHub a label for each name between commas, and for each item of a list of the event.
- `records-place` keeps the issues of a repository or a team that gets a new name, and opens others when the destination points to another one.
- `records-escape` keeps the text of a webhook from mentioning a person, leaving a note on another issue or hiding HTML.
- `records-queue` puts the event in a queue, with a group and a deduplication ID when the queue is FIFO.
- `records-bucket` stores the event under a key of the source, the day and the event, or under a key of the flow, and never over another object.
- `records-secret` keeps tokens and keys out of the page, the attempts and the server log.

## How to get to it (user POV)

- Click **New destination** on **Destinations**, and pick a kind.
- Pick the destination on **New connection**, or open a connection.
- Open an event on **Events** to read what each platform answered.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`. Replace `<SLACK>` below with the `SLACK` that it printed.
- The run never had a source, a destination or an event.

- **Setup.** Create a source and a destination of each kind. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources/new" "fill:Name=shop" "click:Create source" "see:Created shop." "shot:records-source" "visit:/destinations/new" "click:GitHub Issues" "see:permission Issues set to Read and write" "fill:Name=disputes" "fill:Repository=billing" "fill:GitHub token=github_pat_11ACMEsecret00" "click:Create destination" "see:Repository must be owner/name, like acme/billing" "shot:records-error" "fill:Repository=acme/billing" "fill:GitHub token=github_pat_11ACMEsecret00" "click:Create destination" "see:Created disputes." "visit:/destinations/new?kind=linear" "fill:Name=eng" "fill:Team key=ENG" "fill:API key=lin_api_secretsecretsecret00" "click:Create destination" "see:Created eng." "visit:/destinations/new?kind=sqs" "see:sqs:SendMessage" "fill:Name=orders" "fill:Queue URL=<SLACK>/123456789012/orders.fifo" "fill:Access key ID=AKIAIOSFODNN7EXAMPLE" "fill:Secret access key=secretsecret" "click:Create destination" "see:Created orders." "visit:/destinations/new?kind=s3" "see:s3:PutObject" "fill:Name=archive" "fill:Bucket URL=<SLACK>/buckets/acme-events" "fill:Access key ID=AKIAIOSFODNN7EXAMPLE" "fill:Secret access key=secretsecret" "click:Create destination" "see:Created archive." "shot:records-destinations"`. Output ends `OK title="Destinations · Postie"`.
- **URL.** Save the path of the source's URL for the next commands. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/records-source.html > tmp/verify/<RUN_ID>/hook`. The file has one line.
- **First event.** Send a webhook. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" records-first --json '{"dispute":"dp_1","status":"needs_response","reason":"@octocat <!-- x --> #1 https://github.com/acme/orders/issues/5","tags":["bug","p1"]}'`. Stdout is `202`.
- **Labels.** Give an issue the labels of a list, without saving it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/connections/new" "select:disputes@Destination" "see:1 event" "click:JavaScript" "fill:JavaScript=return { body: body.reason, labels: body.tags }" "see:p1" "shot:records-labels"`. `records-labels.png` shows two labels, and the request has `"labels": ["bug", "p1"]`.
- **Issue.** Make an issue of it, test it, and save the connection. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/connections/new" "select:disputes@Destination" "see:1 event" "click:Add a field to the title" "fill:Search fields=status" "click:status" "click:Add a field to the body" "fill:Search fields=reason" "click:reason" "click:Add a field to the same issue for" "fill:Search fields=dispute" "click:dispute" "see:Opens an issue for dp_1. Later events with this value comment on it." "shot:records-opens" "click:Send test" "see:GitHub answered 201 Created. It opened issue #214." "shot:records-tested" "click:JavaScript" "see:Comments on #214." "shot:records-comments" "click:Create connection" "see:Created shop to disputes."`. `records-opens.png` shows the text of the webhook as it is, and its request has a backslash before `<!--`, and `redirect.github.com` in the URL of the issue.
- **Others.** Connect Linear, the queue and the bucket. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/connections/new" "select:eng@Destination" "see:1 event" "click:JavaScript" "fill:JavaScript=return { body: body.reason, key: body.dispute, state: body.status === 'won' ? 'closed' : 'open' }" "see:Opens an issue for dp_1." "shot:records-linear" "click:Create connection" "see:Created shop to eng." "visit:/connections/new" "select:orders@Destination" "see:Deduplication ID" "shot:records-queue" "click:Send test" "see:Test queued" "click:Create connection" "see:Created shop to orders." "visit:/connections/new" "select:archive@Destination" "see:Type application/json" "shot:records-bucket" "click:Send test" "see:Test stored" "click:Create connection" "see:Created shop to archive."`. Output ends `OK title="Connections · Postie"`.
- **Follow-ups.** Send two webhooks about the same dispute, the second one to close it. Run `for status in under_review won; do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" records-$status --json '{"dispute":"dp_1","status":"'$status'","reason":"Evidence is in"}'; sleep 4; done`. Stdout is `202` twice.
- **Arrived.** Read what the platforms got. Run `tee tmp/verify-evidence/<RUN_ID>/records-slack.log < tmp/verify/<RUN_ID>/slack.log`. GitHub has one `POST /repos/acme/billing/issues`, from the test, and two `POST /repos/acme/billing/issues/214/comments`. Linear has one `issueCreate` and then one `issueUpdate`. Each message of the queue has `"MessageGroupId":"shop"`. The bucket has three `PUT`, each with a key of its own.
- **Event.** Read the answers. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/3" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events/3" "toggle:GitHub answered 201" "see:It commented on issue #214." "shot:records-event"`. All four deliveries are **Delivered**.
- **Place.** Point the destination to another repository and back, with a webhook after each. Run `for repository in acme/orders acme/billing; do .claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations/1/edit" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/destinations/1/edit" "fill:Repository=$repository" "click:Save" "see:Updated disputes."; .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" records-place --json '{"dispute":"dp_1","status":"moved","reason":"Now in '$repository'"}'; sleep 4; done; grep -oE '"request":"POST /repos/[^"]*"' tmp/verify/<RUN_ID>/slack.log | tail -2`. The last two lines are `POST /repos/acme/orders/issues` and `POST /repos/acme/billing/issues/214/comments`.
- **Log.** Count the secrets in the server log. Run `grep -cE '11ACMEsecret|secretsecret' tmp/verify/<RUN_ID>/server.log`. Stdout is `0`.
- **Proof.** Cite `records-*.png`, `records-slack.log` and the output of **Log**.

## Gotchas

- The fake Slack stands in for GitHub, Linear, the queue and the bucket. A run reaches GitHub and Linear there through `GITHUB_API_URL` and `LINEAR_API_URL`, which only development reads. It keeps issues and objects until the run stops, and checks no token and no signature.
- The fake knows only the teams `ENG` and `OPS`. Another team key shows how a delivery fails in words.
- **Send test** opens a real issue and stores a real object. A second test of a flow with a key of its own is refused, because an object is at that key already.
- `click:status` needs one match. Two fields whose names share a word make the step fail.
