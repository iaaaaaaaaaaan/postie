# Users

`/users` lists every user of postie with a status. A signed-in user can add a user, give them handles, and turn their access off and on. postie mails a password link to each new user, and deletes no users.

## Sub-features

- `users-list` shows each user with a status: **Owner**, **Active**, **No password**, **Cannot sign in**, or **Deactivated**. A user with a name from the identity provider shows it with the email address under it, and comes first. [SSO](./sso.md) covers the name.
- `users-add` adds a user by email address and mails a password link to that address.
- `users-deactivate` turns off the access of a user at once. You cannot deactivate yourself, and nobody deactivates the owner. With SSO on, only the owner adds, deactivates or reactivates users. [SSO](./sso.md) covers that.
- `users-reactivate` turns the access back on.
- `users-handles` keeps the names that a user has in other tools, such as a GitHub login. [Chats and mail](./chats.md) covers what they are for.
- `users-phone` shows the list without horizontal scrolling, with the navigation at the bottom.

## How to get to it (user POV)

- Click **Users** in the navigation. On a phone, the navigation is the bar at the bottom.
- Click **Add user**, **Edit handles**, **Deactivate**, or **Reactivate** on **Users**.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `EMAIL=admin@example.com` and `PASSWORD=postie-development`.
- The run has no user named `one@example.com`.

- **Add a user.** Try a taken email address, then a new one. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/users" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/users" "shot:users-before" "click:Add user" "path:/users/new" "fill:Email address=admin@example.com" "click:Add user" "see:Email address has already been taken" "shot:user-error" "fill:Email address=one@example.com" "click:Add user" "see:Added one@example.com." "path:/users" "see:No password" "shot:users-after" "mail:1" "shot:user-mail"`. Output ends `OK`. `user-mail.png` shows a mail to `one@example.com`.
- **Turn access off and on.** Deactivate the new user, then reactivate them. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/users" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/users" "click:Deactivate one@example.com" "see:Deactivated one@example.com." "shot:user-deactivated" "click:Reactivate one@example.com" "see:Reactivated one@example.com." "shot:user-reactivated"`. `user-deactivated.png` shows the status **Deactivated** and only **Reactivate** next to `one@example.com`. `admin@example.com` has no **Deactivate**.
- **Phone, light and dark.** Open the list at phone width, and leave it by the bar at the bottom. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "size:390x844" "scheme:light" "visit:/users" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/users" "shot:users-phone-light" "scheme:dark" "shot:users-phone-dark" "click:Account" "path:/account" "see:You sign in with your password." "shot:account-phone-dark"`. Output ends `OK title="Your account · Postie"`.
- **Stored value.** Read the users from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p User.order(:id).pluck(:email_address, :deactivated_at)'`. Output is `[["admin@example.com", nil], ["one@example.com", nil]]`.
- **Proof.** Cite `users-*.png` and `user-*.png` in `tmp/verify-evidence/<RUN_ID>/`.

## Gotchas

- Each button names its user for screen readers, by the email address or by the name with the address after it, so write it whole, such as `click:Deactivate one@example.com` or `click:Deactivate Ada Lovelace (ada@example.com)`. `click:Deactivate` alone matches several buttons.
- postie refuses more than 10 sign-ins in 3 minutes with **Try again later.** Each `browse` call signs in once.
- [Sign-in](./sign-in.md) covers what the link in the mail does.
