# SCIM

Okta, and other SCIM 2.0 clients such as authentik, add users to postie at `/scim/v2/Users`, change their email addresses, and deactivate and reactivate them. Each request carries the SCIM token as a bearer token. Production reads the token from `scim.token` in the Rails credentials, and development from `SCIM_TOKEN`. A blank token turns SCIM off. postie keeps only the `userName`, which is the email address, and `active`. It mails nothing to a user that a client adds, deactivates a user instead of deleting the user, and writes no SCIM request to the server log.

## Sub-features

- `scim-auth` refuses a request without the right bearer token with `401`, and refuses every request while the token is blank.
- `scim-exists` answers `filter=userName eq "<email address>"` in any case, with deactivated users, and refuses other filters with `400`.
- `scim-create` adds a user with `201`, or answers `409` when another user has the `userName`.
- `scim-read` returns a user by id with `200`, or answers `404`.
- `scim-import` lists every user once, in order of id, in pages of `startIndex` and `count`.
- `scim-update` changes the email address with a `PUT` of the whole user or with a `PATCH`.
- `scim-deactivate` deactivates a user with `active` set to `false` in a `PUT` or a `PATCH`, and ends the sessions of the user at once. A repeated request changes nothing.
- `scim-reactivate` reactivates the user with `active` set to `true`.
- `scim-delete` deactivates a user on a `DELETE` and answers `204`, also when the user is already deactivated. postie keeps the user.
- `scim-discovery` describes what postie supports at `/scim/v2/ServiceProviderConfig`, and answers `/scim/v2/Groups` with an empty list, because postie has no groups.
- `scim-errors` answers a body that is not JSON, and every other path or method under `/scim/v2`, with a SCIM error.
- `scim-log` keeps SCIM requests, and the email addresses in them, out of the server log.

## How to get to it (user POV)

The user is an admin of the identity provider. First, put a long random value, such as the output of `openssl rand -hex 32`, in `scim.token` in the credentials of the postie server, as the README shows, and restart postie.

Okta provisions through an app of its own, apart from any app that signs users in to postie, such as an OIDC app:

1. In the Okta Admin Console, add the OIN app **SCIM 2.0 Test App (Header Auth)**, or a Classic SAML or SWA app with SCIM provisioning.
2. Set the username format of the app to the email address, because postie refuses a `userName` that is not an email address.
3. In the SCIM settings of the app, enter these values:
   - Base URL: `<BASE_URL>/scim/v2`
   - Unique identifier field for users: `userName`
   - Authentication: HTTP Header, with the value of `scim.token` as the bearer token
   - Provisioning actions: **Push New Users** and **Push Profile Updates**. Leave **Import Groups** off, because postie has no groups.
4. Under **Provisioning** > **To App**, enable **Create Users**, **Update User Attributes**, and **Deactivate Users**.
5. Assign users to the app. Okta adds each assigned user to postie. When you unassign or deactivate a user in Okta, Okta deactivates the user in postie.

authentik provisions through a SCIM provider:

1. Under **Customization** > **Property Mappings**, create a SCIM provider mapping from a copy of **authentik default SCIM Mapping: User**, and change `"userName": request.user.username` to `"userName": request.user.email`. authentik sends the username as the `userName` by default, and postie refuses a `userName` that is not an email address.
2. Under **Applications** > **Providers**, create a **SCIM Provider** with these values:
   - URL: `<BASE_URL>/scim/v2`
   - Authentication: a token, with the value of `scim.token`
   - Group filter: the group of the users that may use postie. authentik sends only the members of this group, so membership in the group assigns a user to postie.
   - User property mappings: the mapping from step 1, in place of the default user mapping
3. Add the provider to the postie application as a backchannel provider.
4. Add users to the group. authentik adds them to postie at its next full sync. When you deactivate or delete a user in authentik, authentik deactivates the user in postie at once. When you remove a user from the group, authentik deactivates the user in postie only at its next full sync. authentik runs a full sync when you save the provider, every 4 hours by default, and when you run the schedule of the provider by hand.

A user that the identity provider adds has no password, and postie mails the user nothing. With SSO on, the user signs in with SSO, as [SSO](./sso.md) shows. With SSO off, the user can set a password with **Forgot password?** on the sign-in page.

## Driving it with verify

Preconditions:

- A run launched with `verify launch`, and `verify doctor <RUN_ID>` reports all `ok`.
- `verify launch` printed `URL=<URL>`, `EMAIL=admin@example.com`, and `PASSWORD=postie-development`.
- The run has no user but `admin@example.com`.

- **Okta's requests.** Replay what Okta sends: the check that the user exists, create, read, import in pages, a `PUT` that changes the email address, a `PUT` that deactivates, a `PATCH` that reactivates, a create that conflicts, and a wrong token. Run `SCIM_TOKEN="$(cat tmp/verify/<RUN_ID>/scim_token)" .claude/skills/verify-postie/bin/okta-scim <URL>/scim/v2 tmp/verify-evidence/<RUN_ID>`. Each line starts with `ok`. The last lines are `USER_ID=2` and `USER_NAME=<USER_NAME>`, an address that starts with `okta.renamed.`. Use them in the next commands.
- **Not JSON.** Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /scim/v2/Users scim-not-json -H "Authorization: Bearer $(cat tmp/verify/<RUN_ID>/scim_token)" -H 'Content-Type: application/scim+json' --data '{"userName":'`. Stdout is `400`. `scim-not-json.body.txt` has `"scimType":"invalidSyntax"`.
- **Discovery.** Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /scim/v2/ServiceProviderConfig scim-config -H "Authorization: Bearer $(cat tmp/verify/<RUN_ID>/scim_token)"`. Stdout is `200`. `scim-config.body.txt` has `"filter":{"supported":true,"maxResults":100}`. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> '/scim/v2/Groups?startIndex=1&count=100' scim-groups -H "Authorization: Bearer $(cat tmp/verify/<RUN_ID>/scim_token)"`. Stdout is `200`. `scim-groups.body.txt` has `"totalResults":0`.
- **Log.** Count the lines of the server log about SCIM or the user. Run `grep -ciE 'scim|okta' tmp/verify/<RUN_ID>/server.log`. Stdout is `0`, and the exit status is `1`, because grep exits 1 when no line matches.
- **Stored value.** Read the users from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p User.order(:id).pluck(:email_address, :deactivated_at, :password_digest).map { |email, deactivated, digest| [ email, deactivated, digest.present? ] }'`. Output is `[["admin@example.com", nil, true], ["<USER_NAME>", nil, false]]`.
- **Session ends.** Set a password for the user through mail, sign in as the user, deactivate the user through SCIM, and open a screen. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/passwords/new" "fill:Email address=<USER_NAME>" "click:Send password link" "see:Password link sent" "mail:1" "letter:Set password page" "fill:Password=a scim password" "fill:Password confirmation=a scim password" "click:Set password" "see:Password has been set." "visit:/" "fill:Email address=<USER_NAME>" "fill:Password=a scim password" "click:Sign in" "path:/" "shot:scim-signed-in" "run:.claude/skills/verify-postie/bin/verify http <RUN_ID> /scim/v2/Users/2 scim-deactivate --fail -X PATCH -H \"Authorization: Bearer \$(cat tmp/verify/<RUN_ID>/scim_token)\" -H 'Content-Type: application/scim+json' --data '{\"Operations\":[{\"op\":\"replace\",\"value\":{\"active\":false}}]}'" "visit:/events" "path:/session/new" "shot:scim-session-ended" "fill:Email address=<USER_NAME>" "fill:Password=a scim password" "click:Sign in" "see:Try another email address or password." "shot:scim-sign-in-refused"`. Output ends `OK title="Sign in · Postie"`.
- **Deactivated on Users.** Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/users" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/users" "see:<USER_NAME>" "see:Deactivated" "shot:scim-users"`. Output ends `OK title="Users · Postie"`. `scim-users.png` shows the status **Deactivated** and the button **Reactivate** next to `<USER_NAME>`.
- **Delete deactivates.** Reactivate the user, then delete the user twice. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /scim/v2/Users/2 scim-reactivate --fail -X PATCH -H "Authorization: Bearer $(cat tmp/verify/<RUN_ID>/scim_token)" -H 'Content-Type: application/scim+json' --data '{"Operations":[{"op":"replace","value":{"active":true}}]}'`. Stdout is `200`. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /scim/v2/Users/2 scim-delete -X DELETE -H "Authorization: Bearer $(cat tmp/verify/<RUN_ID>/scim_token)"`, and then the same command with the name `scim-delete-again`. Stdout is `204` both times. Run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /scim/v2/Users/2 scim-deleted -H "Authorization: Bearer $(cat tmp/verify/<RUN_ID>/scim_token)"`. Stdout is `200`. `scim-deleted.body.txt` has `"active":false`.
- **Proof.** Cite the output of **Okta's requests**, `okta-*.txt`, `scim-*.txt`, `scim-*.png`, and the output of **Log** and **Stored value** in `tmp/verify-evidence/<RUN_ID>/`.

## Gotchas

- Each run of `okta-scim` adds a user, because postie deletes no users. Its `USER_ID` is `2` only on a fresh run.
- postie answers every `DELETE` of a user with `204` and keeps the user, so a `GET` of the user still answers `200`. RFC 7644 §3.6 asks for `404` after a delete. postie differs on purpose, because it never deletes a user.
- The link in the mail leads to `localhost`. A sign-in there does not carry over to `127.0.0.1`, so **Session ends** visits `/` before it signs in.
- To test with a real Okta, expose the run over HTTPS with a tunnel such as ngrok. Development refuses an unknown host with `403 Blocked hosts`, so launch with `SCIM_TOKEN=<token> RAILS_DEVELOPMENT_HOSTS=.ngrok-free.app .claude/skills/verify-postie/bin/verify launch`. The leading dot allows every subdomain, so you can start the tunnel after the launch prints the port. Then give Okta `https://<tunnel host>/scim/v2` and the same token.
- In development, the mail with the password link is in the server log, with the email address. Run **Log** before **Session ends**.
- The **Log** recipe covers the log of Rails. A proxy in front of postie, such as Thruster in the Docker image or a tunnel, can log the query of the exists check, which holds the email address.
- The server log has no line about a SCIM request. Read the answer that the client shows, such as the provisioning errors in the Okta Admin Console or the tasks of the SCIM provider in authentik, or the evidence of `okta-scim`.
- The exception is a request that fails with `500`, or a query or form body that is not UTF-8, which gets an HTML `400`. For such a request, the server log has the class, the message, and the backtrace of the error, and no line about the request itself. The message of an error can hold a value from the request.
- `test/integration/okta_scim_spec_test.rb` sends the 12 requests of Okta's SCIM 2.0 spec test, `Okta-SCIM-20-SPEC-Test.json`, in Okta's order, and names each step as Okta does. It differs from Okta's file in two ways:
  - It checks no `name.givenName` and no `name.familyName`, because postie keeps no names.
  - It compares the `userName` without case, because postie answers with the `userName` in lowercase. Okta's file compares the case of the `userName` that it sent.
- authentik reads `/scim/v2/ServiceProviderConfig` and keeps the answer for one hour by default. When a create answers `409`, authentik looks for the user with the filter only when that answer says that the filter is supported. Then it links the user that postie already has, such as one that the owner added. The owner is never one, because SCIM does not see it. An authentik that still keeps an older `404` from postie skips the filter until the hour ends. With discovery on, its default, a full sync starts by listing `/scim/v2/Users` and `/scim/v2/Groups`, and an error on either list stops the whole sync.
- Keep discovery on in authentik. When you remove a user from the group and later add the user back, the next full sync links the user again. With discovery on, that sync also sends `active` true. With discovery off, the first sync only links the user after a `409`, and the user stays deactivated in postie until the second full sync.
- authentik also tries to create the group of its group filter with `POST /scim/v2/Groups`. postie answers `404`, so each sync leaves a warning about the group in the tasks of the provider. The users still sync.
