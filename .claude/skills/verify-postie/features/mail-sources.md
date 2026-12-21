# Sources by mail

A service that can only send a mail can still be a [source](./sources.md). A mail server or a mail service passes the mail on to postie, and each mail to the address of a source becomes an [event](./events.md) that the connections of the source send on. Without one, postie gives no source an address, and says what to set up.

## Sub-features

- `mail-off` says what to set up, and shows no address, while postie gets no mail.
- `mail-create` gives a source an address of its own, and says whether a mail ever came to it.
- `mail-wire` shows each mail on the [wire](./wire.md) with its subject, its sender, and its first line, and shows the address there until the first one comes.
- `mail-event` makes an event of each mail, with its sender, subject, text, HTML, and the names of its files.
- `mail-repeat` holds back a mail with the `Message-ID` of another one, and an exact copy of one without it.
- `mail-refused` keeps an automatic answer, a mail that is too large, has too much in its parts, or takes too long to read, and postie's own mail, with the reason.
- `mail-replace` gives the source a new address, while the old one works for as long as the user says. The [change log](./changes.md) says who did it, and has no undo for it.

## How to get to it (user POV)

- Click **New source** on **Sources**, then **By mail**.
- Click the name of a source by mail on **Sources**.
- Send a mail to the address of the source.

## Driving it with verify

Preconditions:

- A run launched with `INBOUND_MAIL_INGRESS=relay INBOUND_MAIL_DOMAIN=in.example.com RAILS_INBOUND_EMAIL_PASSWORD=demo-password .claude/skills/verify-postie/bin/verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`. Replace `<URL>`, `<SLACK>`, and `<EVIDENCE>` below with the values that it printed.
- The run has no sources.
- A file that stands in for the mail server, made with `printf '%s\n' 'curl --silent --output /dev/null --write-out "%{http_code}\n" --user "actionmailbox:${PASSWORD:-demo-password}" --header "Content-Type: message/rfc822" --data-binary @- "$1/rails/action_mailbox/relay/inbound_emails"' > tmp/relay.sh`.

- **Create.** Make a source, which leads to the wire while no event came, and read its address from the page of the source. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:New source" "click:By mail" "path:/sources/mailboxes/new" "shot:mail-new" "fill:Name=Device alerts" "click:Get an address" "see:Created Device alerts." "see:Listening for the first mail to Device alerts" "see:Send a mail here" "see:@in.example.com" "shot:mail-wire-empty" "visit:/sources" "click:Device alerts" "see:No mail yet" "see:@in.example.com" "shot:mail-created" "visit:/destinations/new" "fill:Name=ops" "fill:Webhook URL=<SLACK>/services/ops" "click:Create destination" "see:Created ops." "visit:/connections/new" "select:Device alerts@Source" "wait:Send a mail to the address of Device alerts" "nosee:Webhook URL" "see:On mail" "shot:mail-editor-empty"; grep -oE '[a-z0-9]{24}@in\.example\.com' <EVIDENCE>/mail-created.html | head -1 > tmp/address`.
- **Sample.** Send a sample, and connect the source. The sample is no mail, so the source still says that none came. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Device alerts" "click:Send a sample" "see:Sent a sample. It is event 1." "see:No mail yet" "visit:/connections/new" "select:Device alerts@Source" "wait:Non-compliance" "shot:mail-editor" "click:Create connection" "see:Created Device alerts to ops."`.
- **Mail.** Send a mail in Latin with only HTML, then the same mail again. Run `for i in 1 2; do printf 'From: Backups <backups@example.com>\r\nTo: team@example.com\r\nX-Original-To: %s\r\nMessage-ID: <backup-7@example.com>\r\nSubject: =?iso-8859-1?Q?Sauvegarde_=E9chou=E9e?=\r\nContent-Type: text/html; charset=iso-8859-1\r\n\r\n<p>db-1 is <b>not</b> saved. Caf\351</p>' "$(cat tmp/address)" | sh tmp/relay.sh <URL>; done; sleep 5; grep -c 'Sauvegarde échouée · from backups@example.com\\ndb-1 is not saved. Café' tmp/verify/<RUN_ID>/slack.log`. Stdout is `200` twice, then `1`.
- **Refused.** Send an automatic answer, then a mail of 11 MB, then one with a wrong password. Run `printf 'To: %s\r\nFrom: ada@example.com\r\nAuto-Submitted: auto-replied\r\n\r\nI am away.' "$(cat tmp/address)" | sh tmp/relay.sh <URL>; { printf 'To: %s\r\nFrom: ada@example.com\r\n\r\n' "$(cat tmp/address)"; head -c 11000000 /dev/zero | tr '\0' a; } | sh tmp/relay.sh <URL>; printf 'To: %s\r\n\r\nx' "$(cat tmp/address)" | PASSWORD=wrong sh tmp/relay.sh <URL>`. Stdout is `200`, `200`, `401`.
- **Reload.** Read the source, the event, and what postie refused, in another session. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Device alerts" "see:Works" "see:2 mails refused in the last 7 days." "see:over the limit of 10 MiB" "shot:mail-works" "visit:/" "see:Sauvegarde échouée" "see:db-1 is not saved. Café" "see:2 mails refused at Device alerts" "shot:mail-wire" "visit:/events/2" "see:It came by mail." "see:Sauvegarde échouée" "see:hidden@in.example.com" "shot:mail-event" "visit:/sources/1/refused_requests/1" "see:It is an automatic answer" "see:I am away." "shot:mail-refused" "visit:/sources/1/refused_requests/2" "see:postie kept only the headers of this mail." "size:390x1600" "scheme:dark" "visit:/sources/1" "see:Works" "shot:mail-phone"`.
- **Replace.** Give the source a new address, and mail the old one. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "click:Device alerts" "click:Replace address" "wait:Give the new address" "shot:mail-replace" "click:Replace" "see:Replaced the address of Device alerts. The old one works for 1 day more." "see:Address replaced by admin@example.com" "shot:mail-replaced" "click:Address replaced by admin@example.com" "title:Changes · Postie" "see:replaced the address of Device alerts" "see:No undo: postie never keeps an old address, because whoever has it can send mail." "nosee:$(cut -d@ -f1 tmp/address)" "shot:mail-replace-log"; printf 'To: %s\r\nFrom: ada@example.com\r\nSubject: To the old address\r\n\r\nx' "$(cat tmp/address)" | sh tmp/relay.sh <URL>; .claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events/4" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:To the old address" "see:It came to an address that was replaced"`. The `200` is between the two sessions.
- **Log.** Count the lines of the server log that have the address, or what a mail says. Run `grep -ciE "$(cut -d@ -f1 tmp/address)|backups@|Sauvegarde|I am away" tmp/verify/<RUN_ID>/server.log`. Stdout is `0`.
- **Stored value.** Read the events from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p Event.order(:id).pluck(:request_method, :repeat_of_id)'`. Stdout is `[[nil, nil], ["MAIL", nil], ["MAIL", 2], ["MAIL", nil]]`.
- **Off.** Stop the run, launch one without the three variables, and look at the same page. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources/mailboxes/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:postie gets no mail yet." "see:INBOUND_MAIL_INGRESS" "nosee:Get an address" "shot:mail-off"`, with the new RUN_ID.
- **Proof.** Cite `mail-*.png` and the output of **Mail**, **Refused**, **Log**, and **Stored value**.

## Gotchas

- In development, postie takes the password for the mail server from `RAILS_INBOUND_EMAIL_PASSWORD`. In production, it starts only with the one in the credentials.
- postie reads each mail in a process of its own, with 5 seconds of CPU. On a busy machine an answer can take some seconds more.
- postie answers 200 to a mail that it refuses, and to one for an address that no source has, because the mail server can do nothing about it.
- The conductor of Action Mailbox, `/rails/conductor/action_mailbox/inbound_emails`, does not work, because postie stores no mail.
