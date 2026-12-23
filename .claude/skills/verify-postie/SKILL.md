---
name: verify-postie
description: Launch an isolated postie (Rails 8 web app) instance and drive it in headless Chrome or over HTTP to prove a change works the way a user sees it, with screenshots and response captures as evidence. Use after changing routes, controllers, views, or models in postie, or whenever you need proof that a page or flow actually works.
---

# Verify postie

postie is a Rails 8.1 web app (Ruby 3.4, PostgreSQL, Puma, Hotwire). Users reach it through a browser. Your harness is `.claude/skills/verify-postie/bin/verify`: it starts a private server with its own port, databases, mail, fake Slack, and pidfile, then drives that server with headless Chrome (Capybara + Selenium) or curl.

Run every command from the repo root. Below, `V` means `.claude/skills/verify-postie/bin/verify`.

Before you drive anything, read `features/README.md` and the feature file that matches your change. The feature map is the source of truth for what to verify.

## Launch

```bash
.claude/skills/verify-postie/bin/verify launch
```

Docker must be running. `launch` starts the PostgreSQL container in `compose.dev.yaml`, and every run and worktree shares that container.

This creates `tmp/verify/<RUN_ID>/` and three databases, `postie_verify_<RUN_ID>` for the app, `postie_verify_<RUN_ID>_queue` for Solid Queue, and `postie_verify_<RUN_ID>_cable` for Action Cable (each `-` becomes `_`). It points `DATABASE_URL`, `QUEUE_DATABASE_URL` and `CABLE_DATABASE_URL` at them and saves the URLs in `tmp/verify/<RUN_ID>/database_url`, `tmp/verify/<RUN_ID>/queue_database_url` and `tmp/verify/<RUN_ID>/cable_database_url`. It runs `bin/rails db:prepare` on them, which loads the three schemas and `db/seeds.rb` with the first user, and starts `bin/rails server -b 127.0.0.1` on the first free port in 3900–3999, with its pidfile and the mail that it sends in the run dir. As in development, Puma forks the Solid Queue supervisor, which forks a dispatcher, a worker, and a scheduler. The server accepts SCIM requests with the token in `tmp/verify/<RUN_ID>/scim_token`, which is `SCIM_TOKEN` from the environment or a new random token. It also starts a fake Slack on a free port. When `/up` returns 200 and a worker runs, it prints:

```
RUN_ID=20261209-235959-12345
URL=http://127.0.0.1:3900
SLACK=http://127.0.0.1:52345
EVIDENCE=/…/postie/tmp/verify-evidence/20261209-235959-12345
EMAIL=admin@example.com
PASSWORD=postie-development
```

Save the RUN_ID, because every later command needs it. Sign in with EMAIL and PASSWORD. It takes about 3–5 s to be ready. If it fails, it prints the ends of `server.log` and `fake_slack.log` in `tmp/verify/<RUN_ID>/`, and you then run `stop`.

To sign in with SSO, start the mock identity provider, pass three variables to `launch`, and click **Sign in with SSO**, as `features/sso.md` shows. EMAIL and PASSWORD still sign in through the password form.

### Crash and restart

Two commands act like a server that crashes and comes back:

```bash
.claude/skills/verify-postie/bin/verify kill <RUN_ID>    # kill -9 the server and its job processes at once
.claude/skills/verify-postie/bin/verify start <RUN_ID>   # start the server again on the same database, port, and fake Slack
```

The server leads its own process group, and `kill` sends `SIGKILL` to that whole group, as when a container dies. Before the kill, it prints the processes of the group, one per line as `PID PPID PGID COMMAND`. It refuses when the server does not lead its group. The fake Slack and the databases stay. `start` runs no migration, and appends to the same `server.log`. It refuses while the server runs or the port is taken.

Isolation: each launch gets its own port, databases, mail, fake Slack, and pidfile, so several runs can share the machine with each other and with the user's own `bin/dev` (port 3000, databases `postie_development`, `postie_development_queue` and `postie_development_cable`), which the harness never touches. The one shared thing is `log/development.log`, which every server appends to. Read `tmp/verify/<RUN_ID>/server.log` for your run's log instead.

## Doctor

```bash
.claude/skills/verify-postie/bin/verify doctor <RUN_ID>
```

This is read-only. It checks that the pidfile's process is alive, that the same PID owns the port, that `/up` returns 200, that the run's three databases answer, and that its fake Slack listens. Every line must say `ok`. Run it first whenever anything looks off. If it reports FAIL, stop the run and launch a new one. Never drive a server you did not launch, and never drive port 3000.

## Drive

**Browser (user path, preferred for anything a user sees):**

```bash
.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "title:Sign in · Postie" "shot:home"
```

Steps run in order, and the first failure exits 1 and saves `FAILED.png`/`FAILED.html`:

| Step | Meaning |
| --- | --- |
| `visit:/path` | navigate |
| `back` / `reload` | press Back or reload in the browser |
| `click:Text` | click a link or button by visible text or aria-label (`click_on`) |
| `mail:N` | open `/letter_opener`, and reload it for up to 15 s until it lists N mails |
| `letter:Text` | click a link in the newest mail, after `mail:N` |
| `toggle:Text` | open or close a menu by the text of its `<summary>` |
| `fill:Label=value` | fill a field by label, placeholder, name, or id |
| `paste:Text` | paste Text where the keyboard is, with the paste event that Ctrl+V or Cmd+V sends; `\n` is a line break |
| `check:Label` / `uncheck:Label` / `choose:Label` / `select:Option@Label` | form controls |
| `see:Text` / `wait:Text` | assert visible text (5 s / 15 s wait) |
| `nosee:Text` | assert text is absent |
| `title:Text` | assert the `<title>` |
| `path:/expected` | assert the current path |
| `size:390x844` | set the viewport, which can be narrower than a Chrome window |
| `scheme:dark` | set the preferred color scheme, `light` or `dark` |
| `zone:Asia/Seoul` | set the time zone that the browser says, as after a trip. Without it, that is the zone of this computer |
| `shot:name` | save `name.png` + `name.html` to the evidence dir |
| `run:command` | run a shell command from the repo root, such as a `verify http` request, and fail if it fails |

Prefer labels, button text, and headings over CSS. When you add a view, give its controls real `<label>`s and button text so these steps can find them. One `browse` call is one browser session. Cookies don't carry over between calls, so put a whole journey (for example, sign in, then act) in one call.

**Mail:** postie shows the mail of the run at `/letter_opener` and sends none of it. A job sends each mail after the response, so read mail with `mail:N`, where N counts the mails of the run so far. `"mail:1" "letter:Set password page"` follows the link in the first mail in the same browser. The link leads to `localhost`, so the browser is not signed in there, even after a sign-in at `127.0.0.1`.

**Slack:** postie accepts the URL of the run's fake Slack as the webhook URL of a destination, such as `<SLACK>/services/deploys`. The path of the URL picks the answer:

| Path | Answer |
| --- | --- |
| `/status/<code>` | that status, such as `<SLACK>/status/404` |
| `/slow/<seconds>` | `200 ok` after that many seconds, a whole number below postie's read timeout of 10 s |
| `/down/<times>/<name>` | `503` that many times, then `200 ok`. Each name counts for itself |
| `/limited` | `200 ok` to one message a second, and `429` with `Retry-After: 1` to the others |
| `/v1/spaces/…`, `/_matrix/client/…`, `/bot<token>/sendMessage` | `200` and JSON that names the message, as Google Chat, Matrix and Telegram answer |
| `/repos/…`, `/graphql`, `/buckets/…`, `/<account>/<queue>` as a queue URL | as GitHub, Linear, Amazon S3 and SQS answer, with the issues and the objects that the run made |
| anything else | `200 ok` |

The fake Slack writes each message to `tmp/verify/<RUN_ID>/slack.log` as one line of JSON once it answers, such as `{"at":"2026-12-12T15:10:37.044Z","status":200,"message":{"text":"Hello"}}`. A request that postie signed, for an HTTP endpoint, also has its `path`, `id`, `timestamp`, `signature`, `authorization` and raw `body`. A message for one of the three chats in the table has its `request` line. So does one for a tracker, a queue or a bucket, with its `authorization`. The server of a run reaches Telegram, GitHub and Linear at the fake too, through `TELEGRAM_API_URL`, `GITHUB_API_URL` and `LINEAR_API_URL`, which only development reads. Never give postie the URL of a real channel.

**HTTP (APIs, status codes, redirects, JSON):**

```bash
.claude/skills/verify-postie/bin/verify http <RUN_ID> /up            # print status + headers + body
.claude/skills/verify-postie/bin/verify http <RUN_ID> /up health-up  # save health-up.{status,headers,body}.txt as evidence
.claude/skills/verify-postie/bin/verify http <RUN_ID> /up health-head --head  # pass the arguments after NAME to curl
```

**Data state (side effects):** query the run's own databases. Never query `postie_development`, `postie_development_queue` or `postie_development_cable`.

```bash
DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p User.count'
```

A command that reads the queue or enqueues a job also needs `QUEUE_DATABASE_URL="$(cat tmp/verify/<RUN_ID>/queue_database_url)"`. Without it, the command uses `postie_development_queue`. A command that changes what an open page shows also needs `CABLE_DATABASE_URL="$(cat tmp/verify/<RUN_ID>/cable_database_url)"`, or the page of the run never hears of the change. It has to live a second after the change too, because Solid Cable sends from a thread of its own.

## Evidence

Evidence goes to `tmp/verify-evidence/<RUN_ID>/`, which is gitignored and **survives `stop`**. A proof has:

- the user action and the resulting state: a `shot:` before and after the action, not only the final screen
- side effects checked through a second view: reload or revisit the page in a fresh `browse` call, and/or the `rails runner` query above
- the real user path: drive forms and links, not `rails runner` writes, test-only routes, or direct model calls
- the exact commands you ran and their output, quoted in your report next to the evidence paths

Look at the screenshots you cite (open the PNG) before you claim they show something.

## Cleanup

```bash
.claude/skills/verify-postie/bin/verify stop <RUN_ID>   # kill this run's processes, drop its databases, delete tmp/verify/<RUN_ID>/
.claude/skills/verify-postie/bin/verify list            # runs still on disk
```

`stop` kills only the server, with its job processes, and the fake Slack of that run, then drops only that run's three databases and deletes only its scratch dir, `slack.log` and `server.log` included. Copy them to the evidence dir first if you cite them. Evidence stays. Never `pkill puma`/`ruby`, because that would kill the user's dev server. Stop every run you launched, failed ones included.

## Gotchas

- A fresh run has the first user that `db/seeds.rb` creates, and no other data. If a journey needs data that seeds don't create, add it through the UI as part of the journey, or add it to `db/seeds.rb` as a deliberate change. Don't insert it behind the app's back and call the result a user-path proof.
- The first `browse` on a machine can take ~10 s while selenium-manager fetches a chromedriver that matches the installed Chrome.
- Capybara + selenium-webdriver come from the Gemfile's `test` group. If `BUNDLE_WITHOUT` excludes `test`, `browse` fails to load them.
