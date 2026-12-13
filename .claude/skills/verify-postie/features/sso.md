# Sign-in with SSO

When the operator sets `OIDC_ISSUER`, `OIDC_CLIENT_ID`, and `oidc.client_secret` in the Rails credentials, the sign-in page starts with a **Sign in with SSO** button that leads to one OpenID Connect provider, such as Okta. The first sign-in links the user whose email address the provider has verified, and later sign-ins find that user by the provider's subject. postie refuses everyone else with one message, and shows another message when the provider fails.

## Sub-features

- `sso-button` shows **Sign in with SSO** as the primary button at the top of the sign-in page when `OIDC_ISSUER` is set, then **or**, then the password form with a secondary **Sign in**. When `OIDC_ISSUER` is empty or unset, the page has only the password form, whose **Sign in** is primary.
- `sso-link` signs in the active user with the verified email address and no subject yet, and stores the issuer and the subject.
- `sso-subject` signs in a linked user by the subject, whatever email address the provider sends.
- `sso-refusal` refuses a first sign-in with an email address that is unknown, not verified, or that of a user linked to another subject, and any sign-in of a deactivated user, all with one message.
- `sso-failure` leads back to the sign-in page with another message when the provider or the network fails.
- `sso-active` shows a user with no password as **Active** in the list of users when they are linked to `OIDC_ISSUER`, and as **No password** when the link is to another issuer or SSO is off.

## How to get to it (user POV)

- Click **Sign in with SSO** at the top of the sign-in page, `<URL>/session/new`, then sign in at the identity provider.
- The operator turns it on. For Okta:
  - In the Okta admin console, create an app integration of the type **OIDC - OpenID Connect** and **Web Application**, with the **Authorization Code** grant and a client secret.
  - Set its sign-in redirect URI to `<BASE_URL>/auth/oidc/callback` and **Login initiated by** to **App Only**. postie does not sign in from the tile on the Okta dashboard.
  - Set `OIDC_ISSUER` to `https://<org>.okta.com` for the org authorization server, or to `https://<org>.okta.com/oauth2/default` for the default custom one. Set `OIDC_CLIENT_ID` to the client ID, and `oidc.client_secret` in the credentials to the client secret.
  - Add each person in **Users** with the email address that Okta has for them, before their first sign-in.
- On a developer's machine, **Sign in with SSO** leads to **Mock identity provider**, the page of the mock in `compose.dev.yaml`, not to Okta. Start the mock as **Driving it with verify** shows, start `bin/dev` with `OIDC_ISSUER=http://127.0.0.1:5556/okta OIDC_CLIENT_ID=postie OIDC_CLIENT_SECRET=postie-development`, and open `http://localhost:3000`. Keep the subject and the claims, and click **Sign-in** to sign in as `admin@example.com`.

## Driving it with verify

Preconditions:

- Start the mock identity provider: `docker compose --file compose.dev.yaml --profile oidc up --detach --wait oidc`. It answers on `127.0.0.1:5556`, and every path is an issuer. Wait until `curl -sf http://127.0.0.1:5556/okta/.well-known/openid-configuration` prints JSON.
- Launch with SSO on: `OIDC_ISSUER=http://127.0.0.1:5556/okta OIDC_CLIENT_ID=postie OIDC_CLIENT_SECRET=postie-development .claude/skills/verify-postie/bin/verify launch`. `verify doctor <RUN_ID>` reports all `ok`.
- `<PORT>` below is the port of the `URL` that `verify launch` printed. Every journey starts at `http://localhost:<PORT>`, not at `URL`. See Gotchas.
- The sign-in page of the mock, **Mock identity provider**, has two fields. **Subject** (`username`) becomes the subject, and **Claims** (`claims`) is a JSON object that the mock adds to the tokens. They start with the subject `admin` and the verified email address of the admin.

- **Not verified.** Sign in with the admin's email address, which the provider has not verified. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:http://localhost:<PORT>/session/new" "shot:sso-sign-in" "click:Sign in with SSO" "see:Mock identity provider" "shot:sso-idp" "fill:username=admin-unverified" 'fill:claims={"email":"admin@example.com","email_verified":false}' "click:Sign-in" "path:/session/new" "see:Your SSO account has no access to Postie. Ask a Postie user to add you." "shot:sso-unverified"`. Output ends `OK title="Sign in · Postie"`.
- **Link, then the subject.** Ask for a screen, sign in with the admin's verified email address, sign out, and sign in again with the same subject and another, unverified email address. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:http://localhost:<PORT>/users" "path:/session/new" "click:Sign in with SSO" "fill:username=admin-sub" 'fill:claims={"email":"admin@example.com","email_verified":true}' "click:Sign-in" "path:/users" "see:admin@example.com" "shot:sso-linked" "click:Sign out" "path:/session/new" "click:Sign in with SSO" "fill:username=admin-sub" 'fill:claims={"email":"someone-else@example.com","email_verified":false}' "click:Sign-in" "path:/events" "see:admin@example.com" "shot:sso-by-subject"`. Output ends `OK title="Events · Postie"`.
- **Refusals.** Sign in with an unknown email address, then with the admin's email address and another subject. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:http://localhost:<PORT>/session/new" "click:Sign in with SSO" "fill:username=stranger-sub" 'fill:claims={"email":"stranger@example.com","email_verified":true}' "click:Sign-in" "path:/session/new" "see:Your SSO account has no access to Postie. Ask a Postie user to add you." "shot:sso-unknown" "click:Sign in with SSO" "fill:username=other-sub" 'fill:claims={"email":"admin@example.com","email_verified":true}' "click:Sign-in" "path:/session/new" "see:Your SSO account has no access to Postie. Ask a Postie user to add you." "shot:sso-other-subject"`. Output ends `OK title="Sign in · Postie"`.
- **Failure.** Return to postie with a state that it did not send. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:http://localhost:<PORT>/auth/oidc/callback?code=a-code&state=a-forged-state" "path:/session/new" "see:Sign-in with SSO failed. Try again." "shot:sso-failure"`. Output ends `OK title="Sign in · Postie"`. `tmp/verify/<RUN_ID>/server.log` has `code=[FILTERED]` and no `a-code`.
- **Active.** Add a user, who has no password, then sign in as that user with SSO. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:http://localhost:<PORT>/users/new" "fill:Email address=admin@example.com" "fill:Password=postie-development" "click:Sign in" "path:/users/new" "fill:Email address=jun@example.com" "click:Add user" "see:Added jun@example.com." "see:No password" "shot:sso-badge-no-password" "click:Sign out" "click:Sign in with SSO" "fill:username=jun-sub" 'fill:claims={"email":"jun@example.com","email_verified":true}' "click:Sign-in" "path:/events" "see:jun@example.com" "visit:http://localhost:<PORT>/users" "nosee:No password" "shot:sso-badge-active"`. Output ends `OK title="Users · Postie"`.
- **Stored value.** Read the links from the database of the run. Run `DATABASE_URL="$(cat tmp/verify/<RUN_ID>/database_url)" bin/rails runner 'p User.order(:id).pluck(:email_address, :oidc_issuer, :oidc_subject)'`. Output is `[["admin@example.com", "http://127.0.0.1:5556/okta", "admin-sub"], ["jun@example.com", "http://127.0.0.1:5556/okta", "jun-sub"]]`.
- **Off.** Launch another run without the three variables. Run `.claude/skills/verify-postie/bin/verify browse <RUN_ID> "visit:/session/new" "see:Forgot password?" "nosee:Sign in with SSO" "shot:sso-off"`, which ends `OK title="Sign in · Postie"`. Then run `.claude/skills/verify-postie/bin/verify http <RUN_ID> /auth/oidc sso-off -X POST`, which prints `404`.
- **Proof.** Cite `sso-*.png` in `tmp/verify-evidence/<RUN_ID>/`, the output of **Stored value**, and `sso-off.status.txt`.

## Gotchas

- Cookies belong to a host. In development, postie asks the provider to return to `localhost:<PORT>`, so a journey that starts at `127.0.0.1` loses its state and ends with **Sign-in with SSO failed. Try again.**
- The mock signs in any subject with any claims. Run **Not verified** before **Link, then the subject**, because the admin has no subject only until then.
- `OIDC_ISSUER` must equal the issuer in the discovery document exactly. A trailing slash ends every sign-in with **Sign-in with SSO failed. Try again.** The mock builds the issuer from the host that postie asks, so keep `127.0.0.1` in `OIDC_ISSUER`.
- Only development and test discover an `http://` issuer. Production discovers over https only.
- Some providers send `email_verified: false` for everyone. authentik 2025.10 and later does so by default, through its managed email scope mapping. postie then refuses every first sign-in, until the authentik admin adds a custom email scope mapping that returns `email_verified: true`.
- The mock keeps running after `verify stop`. If you started it, remove only it with `docker compose --file compose.dev.yaml rm --stop --force oidc`. Never run `docker compose down`, which stops the PostgreSQL that every run shares.
- This recipe proves the flow against the mock, not against Okta. `bin/rails test` covers the refusals of a deactivated user, the production redirect URI from `BASE_URL`, the boot without a client, **No password** for a user linked to another issuer, and the code exchange against a fake provider in `test/integration/oidc_code_flow_test.rb`.
