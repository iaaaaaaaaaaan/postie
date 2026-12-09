# Health check

`GET /up` tells a load balancer, uptime monitor, or Kamal deploy whether the app booted without exceptions. It returns 200 with a green page when the app is healthy, and 500 when boot raised.

## Sub-features

- `health-up` returns HTTP 200 with a green `<body>` when the app boots.
- `health-browser` renders as a solid green page in a browser.

## How to get to it (user POV)

- A monitor or Kamal's proxy requests `GET /up`.
- An operator opens `<URL>/up` in a browser.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.

- **Status.** Request the endpoint. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /up health-up`. Stdout is `200`. `health-up.body.txt` contains `<body style="background-color: green">`.
- **Browser view.** Open it as an operator would. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/up" "path:/up" "shot:health-up"`. Output ends `OK`, and `health-up.png` is solid green.
- **Proof.** Cite `tmp/verify-evidence/<RUN_ID>/health-up.status.txt`, `health-up.body.txt`, and `health-up.png`.

## Gotchas

- `/up` checks only that the app booted. It does not query the database, so a 200 says nothing about migrations or data.
- The page has no text, so `see:` steps can't assert on it. Use the HTTP body or the screenshot.
- Production force-SSL settings exclude or redirect `/up` differently. This recipe proves only the development behavior.
