# Chats and mail

A [destination](./destinations.md) can be a channel, chat or room of Discord, Microsoft Teams, Google Chat, Telegram, Matrix or Mattermost, or a mail address. Each kind has its own setup, preview, limits and answers. Where the platform can do it, the events of a connection that share a value, such as the number of a pull request, go into one thread, and a message mentions the [user](./users.md) who has the handle of a value.

## Sub-features

- `chats-setup` creates a destination of each kind, and refuses a URL, token or address that cannot be one. That covers a URL with a character that no request can carry.
- `chats-thread` puts a follow-up in the thread of the first message on Google Chat, Telegram, Matrix and in mail. For the other kinds the editor says why it cannot.
- `chats-mention` mentions the user who has the handle, and says who has none. A value of a GitHub event is a GitHub login. In other events, a name that two users have in two places mentions neither, and the editor says so.
- `chats-escape` shows the text of a webhook as text. No markup and no `@everyone` in it has an effect.
- `chats-move` keeps the message of a flow when the user picks another kind of destination, and says when that kind has no `@here`.
- `chats-mail` sends a mail, with the subject as the title. Without SMTP settings, postie says that mail is off.

## How to get to it (user POV)

- Click **New destination** on **Destinations**, and pick a kind.
- Pick the destination on **New connection**, or open a connection. **Same thread when** is below the flow.
- Click a value in the flow, and click **Mention in chat**.
- Click **Edit handles** next to a user on **Users**.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`. Replace `<SLACK>` below with the `SLACK` that it printed.
- The run never had a source, a destination, an event or a mail.

- **Setup.** Create a source and three destinations. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/sources/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/sources/new" "fill:Name=github" "click:Create source" "see:Created github." "shot:chats-source" "visit:/destinations/new" "see:Microsoft Teams" "shot:chats-kinds" "click:Google Chat" "see:In Google Chat, open" "fill:Name=eng" "fill:Webhook URL=https://example.com/v1/spaces/A" "click:Create destination" "see:Webhook URL must start with https://chat.googleapis.com/" "shot:chats-error" "fill:Webhook URL=<SLACK>/v1/spaces/A/messages?key=secret&token=secret" "click:Create destination" "see:Created eng." "visit:/destinations/new?kind=telegram" "fill:Name=on call" "fill:Bot token=123456789:AAsecretsecretsecretsecretsecretsecret" "fill:Chat ID=-1001234567890" "click:Create destination" "see:Created on call." "visit:/destinations/new?kind=mail" "fill:Name=team" "fill:To=team@example.com" "click:Create destination" "see:Created team." "shot:chats-destinations"`. Output ends `OK title="The wire · Postie"`.
- **URL.** Save the path of the source's URL for the next commands. Run `grep -o '/hooks/[[:alnum:]]*' tmp/verify-evidence/<RUN_ID>/chats-source.html | head -1 > tmp/verify/<RUN_ID>/hook`. The file has one line.
- **First event.** Send a webhook. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" chats-first --json '{"number":45,"title":"<b>Fix</b> *it* @everyone","sender":{"login":"mina"}}'`. Stdout is `202`.
- **Handle.** Give the user a GitHub login and a Google Chat ID. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/users" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/users" "click:Edit handles of admin@example.com" "fill:GitHub login=mina" "fill:Google Chat user ID=107394625510" "click:Save handles" "see:Saved the handles of admin@example.com." "shot:chats-handles"`. Output ends `OK title="Users · Postie"`.
- **Thread and mention.** Connect the source to Google Chat and to Telegram. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/connections/new" "select:eng@Destination" "see:1 event" "click:Add a field to the message" "fill:Search fields=title" "click:title" "click:Add a field to the message" "fill:Search fields=login" "click:sender.login" "click:mina" "click:Mention in chat" "select:number matches (45 here)@Same thread when" "see:The first message for 45. The next ones go in its thread." "see:@mina" "shot:chats-thread" "click:Create connection" "see:Created github to eng." "visit:/connections/new" "select:on call@Destination" "see:1 event" "select:number matches (45 here)@Same thread when" "click:Create connection" "see:Created github to on call."`. Output ends `OK title="The wire · Postie"`.
- **Move.** Give a mail a subject, then look at the same flow for Google Chat. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/connections/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/connections/new" "select:team@Destination" "see:1 event" "click:Add a field to the subject" "fill:Search fields=title" "click:title" "select:number matches (45 here)@Same thread when" "see:<b>Fix</b> *it* @everyone" "shot:chats-mail" "select:eng@Destination" "see:<b>Fix</b> *it* @everyone" "shot:chats-moved" "select:team@Destination" "click:Create connection" "see:Created github to team."`. `chats-moved.png` shows the title over the text, with its asterisks.
- **Follow-ups.** Send two webhooks for one pull request. Run `for n in 1 2; do .claude/skills/verify-postie/bin/verify http <RUN_ID> "$(cat tmp/verify/<RUN_ID>/hook)" chats-follow-$n --json '{"number":46,"title":"<b>Fix</b> *it* @everyone","sender":{"login":"mina"}}'; sleep 3; done`. Stdout is `202` twice.
- **Arrived.** Read what the chats got. Run `tee tmp/verify-evidence/<RUN_ID>/chats-slack.log < tmp/verify/<RUN_ID>/slack.log`. The two lines of Google Chat have the same `threadKey`, a backslash before each `<` and `*` of the title, and `<chat-user data-user=\"users/107394625510\">`. The second line of Telegram has `reply_parameters` with the `message_id` of the first.
- **Mail.** Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/events" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "mail:2" "shot:chats-letters"`. The newest mail has the subject `Re: <b>Fix</b> *it* @everyone`.
- **Refused URL.** Try a URL that no request can use. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations/new?kind=teams" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/destinations/new?kind=teams" "fill:Name=ops" "fill:Webhook URL=https://example.com/a|b?key=secret" "click:Create destination" "see:Webhook URL is not a URL that a request can use." "nosee:key=secret" "shot:chats-refused"`. Output ends `OK title="New destination · Postie"`.
- **Two people.** Give another user the same name in Mattermost, and open the connection again. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/users/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/users/new" "fill:Email address=bob@example.com" "click:Add user" "see:Added bob@example.com." "click:Edit handles of bob@example.com" "fill:Mattermost username=mina" "click:Save handles" "see:Saved the handles of bob@example.com." "visit:/connections" "click:github to eng" "see:mina is the GitHub login of admin@example.com and the Mattermost username of bob@example.com, so it stays plain text." "shot:chats-two-people"`. Output ends `OK title="Edit connection · Postie"`.
- **No @here.** Put `@here` in a message for Slack, then pick Google Chat. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/destinations/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/destinations/new" "fill:Name=alerts" "fill:Webhook URL=<SLACK>/services/a" "click:Create destination" "see:Created alerts." "visit:/connections/new" "select:alerts@Destination" "see:3 events" "click:Insert a mention" "click:@here" "select:eng@Destination" "see:Google Chat has no @here, so the message goes without." "shot:chats-no-here"`. Output ends `OK title="New connection · Postie"`.
- **Log.** Count the secrets in the server log. Run `grep -cE 'AAsecret|key=secret' tmp/verify/<RUN_ID>/server.log`. Stdout is `0`.
- **Proof.** Cite `chats-*.png`, `chats-slack.log` and the output of **Log**.

## Gotchas

- The kinds share the field **Name**. After a click on a kind, wait with `see:` for its hint before you fill in the form.
- The fake Slack stands in for every chat. A run takes its URL as the webhook URL of each kind and as a Matrix homeserver, and reaches Telegram there. Production takes only the hosts of the platforms, and `bin/rails test` covers that.
- The fake accepts every message that it can read. It does not check what a real platform would refuse.
- **Send test** starts and joins no thread.
- A mention and a thread need an event that has the value, so send one before you open the editor.
