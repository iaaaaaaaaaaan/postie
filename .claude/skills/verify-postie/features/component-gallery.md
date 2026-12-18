# Component gallery

In development and test, postie serves two sample pages for its UI components. `/components` shows every component in each variant and state. `/components/explorer` puts them together as an Events screen. Neither page exists in production, needs sign-in, or stores data.

## Sub-features

- `gallery-index` shows every component at `/components`.
- `gallery-explorer` shows the Events screen at `/components/explorer`.
- `gallery-scheme` follows the preferred color scheme, light or dark.
- `gallery-navigation` has the navigation at the left, 240 px wide from 1280 px and 80 px below that, and at the bottom below 768 px.
- `gallery-menu` opens a menu of links, with a check mark next to the current one.
- `gallery-row` opens the details of an event under its row.
- `gallery-dialog` opens the **Export events** dialog.

## How to get to it (user POV)

- Open `<URL>/components` or `<URL>/components/explorer` in a browser.
- On `/components`, click **Open the event explorer**.
- On `/components/explorer`, click **All components**.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.

- **Both pages, light and dark.** Open each page at desktop width. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "size:1440x900" "scheme:light" "visit:/components/explorer" "see:Events received" "shot:explorer-light" "scheme:dark" "shot:explorer-dark" "click:All components" "path:/components" "see:Badges and delivery statuses" "shot:components-dark" "scheme:light" "shot:components-light"`. Output ends `OK title="Components · Postie"`.
- **Navigation.** See it at phone width and at 1024 px. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "size:390x844" "visit:/components/explorer" "see:Targets" "nosee:Destinations" "shot:navigation-phone" "size:1024x900" "see:Targets" "shot:navigation-narrow" "size:1440x900" "see:Destinations" "shot:navigation-wide"`. Output ends `OK title="Events · Postie"`.
- **Menu.** Open a filter. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/components/explorer" "nosee:Last 7 days" "toggle:24 hours" "see:Last 7 days" "shot:menu"`. `menu.png` shows a list with a check mark next to **Last 24 hours**.
- **Event details.** Open a row, then the dialog. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/components/explorer" "nosee:octocat" "click:Details for evt_0001" "see:octocat" "shot:row" "click:Export" "see:Export events" "shot:dialog" "click:Cancel" "nosee:Export events"`. Output ends `OK title="Events · Postie"`.
- **Proof.** Cite the `explorer-*.png`, `components-*.png`, `navigation-phone.png`, `menu.png`, `row.png`, and `dialog.png` files in `tmp/verify-evidence/<RUN_ID>/`.

## Gotchas

- A `shot:` covers the viewport only. For a full page, set a tall viewport first, such as `size:1440x4600`.
- `size:` does not emulate a touchscreen, so controls keep their mouse size. `test/system/components_test.rb` covers touch sizes.
- The navigation links other than **Events** and **Components** go nowhere, because those pages do not exist yet.
- This recipe does not check contrast, text size, target size, or overflow. `bin/rails test:system` does.
