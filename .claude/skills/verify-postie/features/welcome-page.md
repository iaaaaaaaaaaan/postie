# Welcome page

In development, while `config/routes.rb` defines no `root`, visiting `/` shows the Rails welcome page: a Rails logo with the Rails, Rack, and Ruby versions. It is the only page a user can currently see, and it disappears once the app defines a root route.

## Sub-features

- `welcome-render` shows the Rails logo page with title `Ruby on Rails 8.1.4.1`.
- `welcome-versions` lists `Rails version:`, `Rack version:`, and `Ruby version:`.

## How to get to it (user POV)

- Open `<URL>/` in a browser.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `config/routes.rb` has no `root` line.

- **Open the page.** Visit the site root. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "title:Ruby on Rails 8.1.4.1" "see:Rails version: 8.1.4.1" "see:Rack version:" "see:Ruby version: ruby 3.4" "shot:welcome"`. Output ends `OK title="Ruby on Rails 8.1.4.1"`.
- **Status.** Confirm it is a normal 200 and not an error page. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> / welcome`. Stdout is `200`.
- **Proof.** Cite `tmp/verify-evidence/<RUN_ID>/welcome.png` (Rails logo and version lines visible), `welcome.html`, and `welcome.status.txt`.

## Gotchas

- The title tracks the Rails version. After a Rails upgrade, change `title:` and `see:Rails version:` here to match.
- Once a `root` route exists, this page is gone. Replace this file with a feature file for whatever the new root shows, and don't keep asserting on the welcome page.
- The page exists only in development. In production, `/` without a root returns 404.
