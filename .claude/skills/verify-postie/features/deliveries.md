# Deliveries

For each webhook, postie stores one delivery for each connection of the source, and a job sends its message to Slack. The deliveries table holds the state of each message, and the queue only starts the jobs. When Slack answers `429` or `5xx`, does not answer in time, or cannot be reached, the delivery is **Retrying**, and postie tries again later, for up to 3 hours. A TLS error, a redirect, and any other answer fail at once. postie keeps the request and the answer of each try, and the event shows them under the delivery. When the server dies while jobs send messages, the queue marks those jobs failed and never runs them again. Every 5 minutes, postie gives a new job to each unfinished delivery more than 5 minutes past its attempt, so those messages still go to Slack.

## Sub-features

- `deliveries-attempts` shows one line for each of the last 12 tries: when postie sent the request, what Slack answered, and how long that took. The line opens to the request and the response. The last try of a **Retrying** or **Failed** delivery is open, under the time of the next try. Three or more tries in a row with the same answer fold into one line, all but the last.
- `deliveries-retry` keeps a delivery **Retrying** when Slack answers `429` or `5xx`, or does not answer in 10 s. postie tries again after the `Retry-After` of a `429`, or else after as long as it has tried so far: 1, 1, 2, 4, 8, 16, then 30 minutes.
- `deliveries-give-up` fails a delivery with `postie gave up.` when the next try would come more than 3 hours after the webhook.
- `deliveries-rate-limit` sends each of many webhooks that arrive at once to a channel that takes one message a second, once each.
- `deliveries-recover` sends a message whose job died with the server, within 10 minutes of its attempt. Slack can get such a message twice, because the server can die after Slack took it.

## How to get to it (user POV)

- A service sends a webhook to a source that has a connection. postie answers `202`, and a job sends the message.
- The server dies at once, as when its container is killed, and starts again.
- Open the event to see its **Deliveries**. Click a try to open or close its request and response.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- Replace `<SLACK>` below with the `SLACK` that `verify launch` printed.
- The run never had a source, a destination, or an event.

- **Connect.** Create a source, a destination on the slow path of the fake Slack, and a connection. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources/new" "fill:Name=github" "click:Create source" "see:Created github." "shot:delivery-source" "visit:/destinations/new" "fill:Name=deploys" "fill:Webhook URL=<SLACK>/slow/8" "click:Create destination" "see:Created deploys." "visit:/connections/new" "see:On webhook" "click:Create connection" "see:Created github to deploys." "shot:delivery-connection"`. Output ends `OK title="Connections · Postie"`.
- **URL.** Save the path of the source's URL for the next commands. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/delivery-source.html > tmp/verify/<RUN_ID>/hook`. The file has one line.
- **Receive, then kill.** Send 5 webhooks, and kill the server while the worker waits for Slack. The fake Slack answers each message after 8 s, and the worker runs 3 jobs at a time. Run `for number in $(seq 5); do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" delivery-receive --json "{\"number\":$number}"; done; sleep 3; .claude/skills/verify-postie/bin/verify kill <RUN_ID> | tee tmp/verify-evidence/<RUN_ID>/delivery-kill.txt`. Stdout is `202` 5 times, then 5 processes: `puma`, `solid-queue-fork-supervisor`, `solid-queue-dispatcher`, `solid-queue-worker`, and `solid-queue-scheduler`. The last line is `killed process group <PID> of <RUN_ID>`.
- **Left behind.** Read what the kill left. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" QUEUE_DATABASE_URL="$(cat tmp/verify/<RUN_ID>/queue_database_url)" bin/rails runner 'p Delivery.pluck(:status).tally, SolidQueue::ClaimedExecution.count'`. Output is `{"pending" => 5}` and `3`.
- **Start.** Start the server again. Run `.claude/skills/verify-postie/bin/verify start <RUN_ID>`. Output starts `RUN_ID=<RUN_ID>`.
- **Stored value.** Wait 10 minutes, and do not run `Delivery.recover` yourself. Then read the deliveries and the failed jobs. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" QUEUE_DATABASE_URL="$(cat tmp/verify/<RUN_ID>/queue_database_url)" bin/rails runner 'p Delivery.order(:id).pluck(:id, :status), SolidQueue::FailedExecution.all.map { [ it.job.arguments["arguments"], it.exception_class ] }'`. Output is `[[1, "delivered"], [2, "delivered"], [3, "delivered"], [4, "delivered"], [5, "delivered"]]` and 3 failed jobs with `SolidQueue::Processes::ProcessPrunedError`, one for each delivery that was in flight.
- **Recovered.** Find the jobs that the recovery gave. Run `grep '\[SolidQueue::RecurringJob\].*Enqueued DeliveryJob' tmp/verify/<RUN_ID>/server.log`. Stdout has 3 lines, one for each delivery that was in flight, such as `… Enqueued DeliveryJob (Job ID: …) to SolidQueue(default) with arguments: 1`.
- **Slack.** Read what Slack received, and keep it as evidence. Run `tee tmp/verify-evidence/<RUN_ID>/delivery-slack.log < tmp/verify/<RUN_ID>/slack.log`. Stdout has 8 lines with `"status":200`. Each of the 3 events that were in flight has two lines: the fake Slack answered them after the kill, though postie never read the answer, and the recovery sent them again.
- **Refuse.** Run the next steps after **Slack**, so that the next webhook makes event 6. Point the destination at a Slack that answers `503`. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:deploys" "fill:Webhook URL=<SLACK>/status/503" "click:Save" "see:Updated deploys."`. Output ends `OK title="Destinations · Postie"`.
- **Receive again.** Send a webhook. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" delivery-retry --json '{"number":6}'`. Stdout is `202`.
- **Retrying.** See the answer of Slack in the open try of the delivery, then let Slack take messages again. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/6" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events/6" "see:Retrying" "see:Next try" "see:Slack answered 503" "see:no_service" "shot:delivery-retrying" "click:Destinations" "path:/destinations" "click:deploys" "fill:Webhook URL=<SLACK>/services/deploys" "click:Save" "see:Updated deploys."`. Output ends `OK title="Destinations · Postie"`.
- **Retried.** Wait 1 minute after **Receive again**. Then see the delivery with its two tries, both closed, and open the first. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/6" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/events/6" "see:Delivered" "see:Slack answered 200" "nosee:no_service" "toggle:Slack answered 503" "see:no_service" "shot:delivery-retried"`. Output ends `OK title="Event 6 · Postie"`. `slack.log` has two more lines for event 6, the first with `"status":503` and the second with `"status":200`.
- **Limit.** Point the destination at the fake Slack that takes one message a second. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:deploys" "fill:Webhook URL=<SLACK>/limited" "click:Save" "see:Updated deploys."`. Output ends `OK title="Destinations · Postie"`.
- **Burst.** Send 100 webhooks, 16 at a time. Run `seq 100 | xargs -P 16 -I{} curl -s -o /dev/null -w '%{http_code}\n' --json '{"number":{}}' "http://127.0.0.1:$(cat tmp/verify/<RUN_ID>/port)$(cat tmp/verify/<RUN_ID>/hook)" | sort | uniq -c`. Stdout is `100 202`.
- **Once each.** Wait 3 minutes. Then read the deliveries of the newest 100 events, and count the messages that Slack took for each. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" QUEUE_DATABASE_URL="$(cat tmp/verify/<RUN_ID>/queue_database_url)" bin/rails runner 'ids = Event.order(:id).last(100).map(&:id); taken = File.foreach("tmp/verify/<RUN_ID>/slack.log").map { JSON.parse(it) }.select { it["status"] == 200 }.map { it["message"]["text"][%r{/events/(\d+)\|}, 1].to_i }.tally; p Delivery.where(event_id: ids).group(:status).count, ids.map { taken[it] }.tally'`. Output is `{"delivered" => 100}` and `{1 => 100}`: Slack took each message once.
- **Proof.** Cite `delivery-*.png`, `delivery-kill.txt`, `delivery-slack.log`, and the output of **Left behind**, **Stored value**, **Recovered**, and **Once each**.

## Gotchas

- Run the kill within 8 s of the last webhook, while the worker still waits for Slack. After that, the jobs end and nothing is in flight.
- The queue fails a job only when it prunes the dead worker, after the worker misses its heartbeat for 5 minutes. Until then, `SolidQueue::FailedExecution` is empty.
- The recovery runs at every fifth minute of the clock, such as 00:05 and 00:10. It takes a delivery at its first run more than 5 minutes after the attempt, so a message waits up to 10 minutes.
- The dispatcher moves a job to the worker within 1 s of its time, so **Retried** can take a few seconds more than 1 minute.
- In **Burst**, the fake Slack answers about 30 requests with `429` for each message that it takes. In 3 bursts of 100, Slack took the last message 142 to 147 s after the first.
- `verify stop` deletes `slack.log` and `server.log`. Copy them to the evidence dir first.
