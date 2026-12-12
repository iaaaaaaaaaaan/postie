# Deliveries

For each webhook, postie stores one delivery for each connection of the source, and a job sends its message to Slack. The deliveries table holds the state of each message, and the queue only starts the jobs. When the server dies while jobs send messages, the queue marks those jobs failed and never runs them again, so their deliveries stay **Pending**.

## Sub-features

- `deliveries-crash` keeps a delivery **Pending** when the server dies while its job sends the message. The queue fails that job about 5 minutes after the server starts again.

## How to get to it (user POV)

- A service sends a webhook to a source that has a connection. postie answers `202`, and a job sends the message.
- The server dies at once, as when its container is killed, and starts again.
- Open the event to see its **Deliveries**.

## Driving it with verify

Preconditions:

- A run launched with `verify launch --jobs`, and `verify doctor <RUN_ID>` reports all `ok`.
- Replace `<SLACK>` below with the `SLACK` that `verify launch` printed.
- The run never had a source, a destination, or an event.

- **Connect.** Create a source, a destination on the slow path of the fake Slack, and a connection. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources/new" "fill:Name=github" "click:Create source" "see:Created github." "shot:delivery-source" "visit:/destinations/new" "fill:Name=deploys" "fill:Webhook URL=<SLACK>/slow/8" "click:Create destination" "see:Created deploys." "visit:/connections/new" "see:On webhook" "click:Create connection" "see:Created github to deploys." "shot:delivery-connection"`. Output ends `OK title="Connections · Postie"`.
- **URL.** Save the path of the source's URL for the next commands. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/delivery-source.html > tmp/verify/<RUN_ID>/hook`. The file has one line.
- **Receive, then kill.** Send 5 webhooks, and kill the server while the worker waits for Slack. The fake Slack answers each message after 8 s, and the worker runs 3 jobs at a time. Run `for number in $(seq 5); do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" delivery-receive --json "{\"number\":$number}"; done; sleep 3; .claude/skills/verify-postie/bin/verify kill <RUN_ID> | tee tmp/verify-evidence/<RUN_ID>/delivery-kill.txt`. Stdout is `202` 5 times, then 4 processes: `puma`, `solid-queue-fork-supervisor`, `solid-queue-dispatcher`, and `solid-queue-worker`. The last line is `killed process group <PID> of <RUN_ID>`.
- **Left behind.** Read what the kill left. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Delivery.pluck(:status).tally, SolidQueue::ClaimedExecution.count'`. Output is `{"pending" => 5}` and `3`.
- **Start.** Start the server again. Run `.claude/skills/verify-postie/bin/verify start <RUN_ID>`. Output starts `RUN_ID=<RUN_ID>`.
- **Stored value.** Wait 10 minutes. Then read the deliveries and the failed jobs. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Delivery.order(:id).pluck(:id, :status), SolidQueue::FailedExecution.all.map { [ it.job.arguments["arguments"], it.exception_class ] }'`. Output is `[[1, "pending"], [2, "pending"], [3, "pending"], [4, "delivered"], [5, "delivered"]]` and 3 failed jobs, one for each pending delivery, with `SolidQueue::Processes::ProcessPrunedError`. The worker can take any 3 of the 5 jobs, so the numbers can differ.
- **Slack.** Read what Slack received, and keep it as evidence. Run `tee tmp/verify-evidence/<RUN_ID>/delivery-slack.log < tmp/verify/<RUN_ID>/slack.log`. Stdout has 5 lines with `"status":200`, one for each event. The fake Slack answers the 3 messages that were in flight, though postie was dead and did not read the answer.
- **Proof.** Cite `delivery-*.png`, `delivery-kill.txt`, `delivery-slack.log`, and the output of **Left behind** and **Stored value**.

## Gotchas

- Run the kill within 8 s of the last webhook, while the worker still waits for Slack. After that, the jobs end and nothing is in flight.
- The queue fails a job only when it prunes the dead worker, after the worker misses its heartbeat for 5 minutes. Until then, `SolidQueue::FailedExecution` is empty.
- `verify stop` deletes `slack.log` and `server.log`. Copy them to the evidence dir first.
- Development keeps the queue tables in the run's database. Production keeps them in a separate database, `postie_production_queue`, which this recipe does not reproduce.
