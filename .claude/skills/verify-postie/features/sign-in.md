# Sign-in

Every screen of postie needs a signed-in user. A visitor lands on the sign-in page, and reaches the requested screen after sign-in. A user sets a password through a password link, which postie mails to a new user and to a user who forgot the password.

## Sub-features

- `sign-in-required` leads a visitor from any screen to the sign-in page.
- `sign-in-form` signs in with an email address and a password. Every refusal shows the same message.
- `sign-in-return` leads back to the screen that the visitor asked for.
- `sign-in-back` leads a signed-in person from `/session/new` to the wire, also with Back, so nobody signs in twice.
- `sign-out` ends the session. Back shows no page of the person who signed out.
- `set-password` sets a password through a link that works once.
- `forgot-password` mails a password link. The notice is the same for an email address that no user has.
- `sign-in-bodies` reads no JSON, and no more than 512 KB of a form, from anyone, here and on every other page.

## How to get to it (user POV)

- Open `<URL>/` or any other screen while signed out.
- Click **Sign out** in the navigation. On a phone, click **Account** in the bar at the bottom first.
- Click **Forgot password?** on the sign-in page. A password link that no longer works leads there too.
- Click the link in a mail from postie. [Users](./users.md) covers the mail to a new user.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.

- **Sign-in required.** Request a screen without a session. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /users users-signed-out`. Stdout is `302`. `users-signed-out.headers.txt` has a `location:` that ends `/session/new`.
- **Refusal.** Sign in with a wrong password. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "path:/session/new" "fill:Email address=admin@example.com" "fill:Password=wrong" "click:Sign in" "see:Try another email address or password." "shot:sign-in-refused"`. Output ends `OK title="Sign in · Postie"`.
- **Sign in and sign out.** Ask for a screen, sign in, and sign out. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/users/new" "shot:sign-in" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/users/new" "see:admin@example.com" "shot:signed-in" "click:Sign out" "path:/session/new" "visit:/users" "path:/session/new" "shot:signed-out"`. Output ends `OK title="Sign in · Postie"`.
- **Back.** Sign in, take the first step, and go back. Then sign out, and go back to pages that the browser loaded one by one. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "see:What should postie listen to?" "back" "path:/" "see:What should postie listen to?" "reload" "path:/" "visit:/session/new" "path:/" "shot:sign-in-back" "visit:/users" "see:Add user" "visit:/sources" "click:Sign out" "path:/session/new" "back" "path:/session/new" "back" "path:/session/new" "nosee:Add user" "shot:signed-out-back"`. Output ends `OK title="Sign in · Postie"`.
- **New user.** Add a user, follow the link in the mail, set a password, sign in as the new user, and open the link again. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/users/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/users/new" "fill:Email address=new@example.com" "click:Add user" "see:Added new@example.com." "mail:1" "shot:mail" "letter:Set password page" "see:Set password" "shot:set-password" "fill:Password=a new password" "fill:Password confirmation=a new password" "click:Set password" "see:Password has been set." "fill:Email address=new@example.com" "fill:Password=a new password" "click:Sign in" "path:/" "shot:new-user" "mail:1" "letter:Set password page" "path:/passwords/new" "see:Password link is invalid or has expired." "shot:link-used"`. Output ends `OK title="Forgot password? · Postie"`. `mail.png` shows a mail to `new@example.com`.
- **Forgot password.** Ask for a link as the new user, follow the link in the mail, set another password, and sign in with it. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/" "click:Forgot password?" "path:/passwords/new" "shot:forgot-password" "fill:Email address=new@example.com" "click:Send password link" "see:Password link sent" "mail:2" "letter:Set password page" "see:Set password" "fill:Password=another password" "fill:Password confirmation=another password" "click:Set password" "see:Password has been set." "fill:Email address=new@example.com" "fill:Password=another password" "click:Sign in" "path:/" "shot:another-password"`. Output ends `OK title="The wire · Postie"`.
- **Long bodies.** Send 30 MB of JSON, the same without a length, and 500 KB. Run `ruby -e 'print "[#{"{}," * 10_000_000}{}]"' > tmp/verify/<RUN_ID>/long.json && .claude/skills/verify-postie/bin/verify http <RUN_ID> /session body-long --max-time 5 --header 'Content-Type: application/json' --data-binary @tmp/verify/<RUN_ID>/long.json && .claude/skills/verify-postie/bin/verify http <RUN_ID> /session body-chunked --max-time 5 --header 'Transfer-Encoding: chunked' --header 'Content-Type: application/json' --data-binary @tmp/verify/<RUN_ID>/long.json && head -c 500000 tmp/verify/<RUN_ID>/long.json | .claude/skills/verify-postie/bin/verify http <RUN_ID> /session body-short --max-time 5 --header 'Content-Type: application/json' --data-binary @-`. Stdout is `413`, `413` and `422`. `grep -c '{}, {}' tmp/verify/<RUN_ID>/server.log` prints `0`, because Rails logs the parameters that it reads, and it read none of these.
- **Proof.** Cite `users-signed-out.*.txt`, `body-*.txt`, `sign-in*.png`, `signed-*.png`, `mail.png`, `set-password.png`, `new-user.png`, `link-used.png`, `forgot-password.png`, and `another-password.png` in `tmp/verify-evidence/<RUN_ID>/`.

## Gotchas

- Only an `https://` address or this machine clears the pages that the browser kept at a sign-out. Without JavaScript, the browser still keeps the one page that the person signed out from.
- postie refuses more than 10 sign-ins in 3 minutes with **Try again later.** Put a whole journey in one `browse` call, because each call starts signed out.
- postie refuses more than 3 password links for one email address in 15 minutes, and more than 10 from one IP address in 3 minutes, also with **Try again later.**
- A password has at least 12 characters.
- A new user has a password only after the **New user** recipe, so run it before **Forgot password**.
- This recipe does not wait for a session to end after 7 days, or for a link to expire after 24 hours. It also does not show a postie that cannot send mail, because that needs a production server. `bin/rails test` and `bin/rails test:system` cover all three.
