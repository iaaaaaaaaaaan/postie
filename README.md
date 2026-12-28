# postie

<p align="center">
  <img src="app/assets/images/postie-character.svg" alt="Postie, a mail carrier in a P cap, walking off with a parcel" width="360">
</p>

postie turns webhooks into messages. A service such as GitHub sends its webhooks to postie, and postie sends messages about them to Slack, Discord or an HTTP endpoint. You choose in the browser which events become messages and what the messages say, without code. You run postie on your own server.

## What postie works with

| What | Checked with |
| --- | --- |
| GitHub | A real repository |
| Slack, Discord | A real channel of each |
| Amazon SNS | [AWS's documentation](https://docs.aws.amazon.com/sns/latest/dg/sns-message-and-json-formats.html), and messages that Amazon SNS signed for the tests of its [SDK for Java](https://github.com/aws/aws-sdk-java-v2/tree/master/services-custom/sns-message-manager), not an AWS account. postie checks each signature with a certificate from AWS, so its server has to reach AWS. |
| Other senders of webhooks | The examples and libraries of [Standard Webhooks](https://github.com/standard-webhooks/standard-webhooks/blob/main/spec/standard-webhooks.md). postie checks no other form of signature. |
| SSO with OpenID Connect, SCIM 2.0 | authentik 2026.11, and no other identity provider |

## Install

> [!NOTE]
> postie has no release yet, so there is no image to download. Until then, build it yourself before step 3:
>
> ```sh
> git clone https://github.com/iaaaaaaaaaaan/postie.git source
> docker build --tag ghcr.io/iaaaaaaaaaaan/postie:0 source
> ```
>
> To upgrade, run `git -C source pull` and build it again, in place of `docker compose pull`.

You need a server with [Docker](https://docs.docker.com/engine/install/) and 2 GB of memory for postie, and a domain that leads to it.

1. Get `compose.yaml`:

   ```sh
   mkdir postie && cd postie
   curl --remote-name https://raw.githubusercontent.com/iaaaaaaaaaaan/postie/main/compose.yaml
   ```

2. Write your address and the account of [the owner](#the-owner) to a file named `.env`:

   ```sh
   BASE_URL=https://postie.example.com
   TLS_DOMAIN=postie.example.com
   POSTIE_OWNER_EMAIL=you@example.com
   POSTIE_OWNER_PASSWORD=''
   ```

   The password needs 12 characters or more. With `TLS_DOMAIN`, postie gets a certificate from Let's Encrypt. For that, the ports 80 and 443 of the server have to be open to the internet. Leave it out [behind a reverse proxy](#behind-a-reverse-proxy), or to try postie on your own computer with `BASE_URL=http://localhost`.

3. Add the secrets of your postie to the file:

   ```sh
   chmod 600 .env
   echo "SECRET_KEY_BASE=$(docker compose run --rm postie bin/rails secret)" >> .env
   docker compose run --rm postie bin/rails db:encryption:init |
     awk -F '[: ]+' '/^  /{ print "ACTIVE_RECORD_ENCRYPTION_" toupper($2) "=" $3 }' >> .env
   ```

   These keys open the secrets in postie's database, and postie does not start on its data without them. Keep a copy of `.env` in a safe place.

4. Start postie:

   ```sh
   docker compose up --detach --wait
   ```

   If it does not start, `docker compose logs postie` says why.

5. Open your address and sign in as the owner. postie leads you to your first message.

postie keeps its data in the volume `postie_storage`. The volume has to be on a disk of the server, not on a network drive.

### Behind a reverse proxy

Leave `TLS_DOMAIN` out of `.env`, and write this port into `compose.yaml` in place of the two ports there:

```yaml
    ports:
    - "127.0.0.1:3000:80"
```

The proxy has to redirect `http` to `https`, and let through WebSocket connections and webhooks of up to 25 MiB.

### The owner

The first start creates the owner, who makes projects and deactivates users. postie has one owner. To make somebody else the owner, choose **Make owner** in their menu on the page of the users. When the owner cannot sign in, do it on the server:

```sh
# Make another user the owner:
docker compose exec postie bin/rails users:make_owner EMAIL=ada@example.com

# Print a link that sets a new password, also for any other user. Open it at your BASE_URL:
docker compose exec postie bin/rails users:password_link EMAIL=ada@example.com

# Give the owner another email address:
docker compose exec postie bin/rails users:owner_email EMAIL=ada@example.com
```

## Settings

The settings are in `.env`. Put a password between single quotes. After a change, run `docker compose up --detach --wait`.

| Variable | Value |
| --- | --- |
| `BASE_URL` | Required. The address at which people and senders of webhooks reach postie. With `https`, a browser that has opened postie opens this host name only over HTTPS for a week, on every port. |
| `SECRET_KEY_BASE`, `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY`, `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT` | Required. The secrets from step 3 of [Install](#install). Do not change them. |
| `POSTIE_OWNER_EMAIL`, `POSTIE_OWNER_PASSWORD` | Required for the first start, which creates [the owner](#the-owner). |
| `TLS_DOMAIN` | The domain for which postie gets a certificate. |
| `SMTP_ADDRESS`, `MAILER_FROM_ADDRESS` | Your mail server, and the sender of postie's mail. Without them, postie sends no mail, such as a password link or an alert. |
| `SMTP_PORT` | `587` by default. `465` uses TLS from the start. |
| `SMTP_USERNAME`, `SMTP_PASSWORD` | For a mail server that asks for them. |
| `SMTP_AUTHENTICATION` | `plain` by default, or another way to sign in to your mail server, such as `login`. |
| `OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET` | [Sign-in with SSO](#sso). |
| `SCIM_TOKEN` | [SCIM](#scim). |
| `EVENT_RETENTION_DAYS` | Days that postie keeps an event, `30` by default. |
| `RAILS_LOG_LEVEL` | `info` by default. |
| `RAILS_MAX_THREADS` | Threads of the web server, `3` by default. |
| `JOB_CONCURRENCY` | Processes for background jobs, `1` by default. |
| `http_proxy`, `no_proxy` | An HTTP proxy for the requests that postie sends, and the hosts that go around it. |

## SSO

People can sign in through any identity provider that follows OpenID Connect.

1. At your identity provider, add postie as a web app with the authorization code flow, a client secret, and the scopes `openid`, `email` and `profile`. The redirect URI is `<BASE_URL>/auth/oidc/callback`. For a link to postie on the provider's dashboard, use `<BASE_URL>/auth/oidc/initiate`.
2. Set `OIDC_ISSUER` to the `issuer` in the provider's `.well-known/openid-configuration`, exactly as it is there. Set `OIDC_CLIENT_ID` and `OIDC_CLIENT_SECRET` too.

Whoever signs in for the first time gets an account, and sees nothing until an admin adds them to a project. An admin can also add a person by email address before that. With SSO on, only [the owner](#the-owner) signs in with a password. A session lasts 7 days, also when a person leaves your identity provider meanwhile. The owner can end it at once by deactivating them, and [SCIM](#scim) does that by itself.

In authentik, for example:

1. Add an application with the provider type **OAuth2/OpenID Connect**, the redirect URI as **Strict**, and the dashboard link as **Launch URL**.
2. Replace the provider's default `email` scope mapping, as [authentik's guide](https://docs.goauthentik.io/add-secure-apps/providers/oauth2/verify-email-address/) shows. The default says that no address is verified, and postie refuses such a first sign-in.
3. Set `OIDC_ISSUER` to `https://<authentik host>/application/o/<application slug>/`, with the slash at the end.

## SCIM

An identity provider that follows SCIM 2.0 can add the people who use postie, and deactivate them when they leave. Set `SCIM_TOKEN` to a random token, such as the output of `openssl rand -hex 32`. Give the provider the address `<BASE_URL>/scim/v2` and the token as a bearer token. The `userName` of each person has to be their email address. With SCIM on, only people of whom the provider has told postie can sign in, so after you turn it on, everybody but the owner waits for the provider's first sync. A new person is in no project until an admin adds them to one. The provider can reactivate a person whom it deactivated, but nobody whom the owner deactivated. When you turn SCIM off, whoever only the provider had stopped can sign in again. postie has no groups.

In authentik, for example:

1. Create a **SCIM Provider Mapping** with the expression of **authentik default SCIM Mapping: User**, and change `request.user.username` in it to `request.user.email`.
2. Create a **SCIM Provider** with the address, the token, and your mapping in place of the default user mapping.
3. Bind postie's application to the group of the people who use postie. Without a binding, authentik sends all of its users.
4. Add the SCIM provider to the application under **Backchannel Providers**.

Deactivating a person in authentik takes effect at once. A change of the group waits for authentik's next full sync.

## Watch

When messages stop arriving, or a field that a message uses goes missing, postie says so once, and once more when it is over: in the channel that you choose under **Destinations**, or else by mail to the admins of the project.

`<BASE_URL>/ready` answers 200 while postie stores webhooks and sends messages, and 503 with the reason when it does not. Let a monitor on another server ask it, because a postie that is down cannot tell anybody.

`docker compose logs postie` shows the log. The URL of a webhook can be in it, and whoever has that URL can send webhooks to your postie. So show the log only to people who run postie.

## Backup

Back up `.env` and the database, and keep them apart: together they give away the secrets of your sources and destinations. Keep both, because postie does not start on a database without the keys that are in its `.env`.

These commands copy the database while postie runs. They need as much free space in the volume as the database takes:

```sh
docker compose exec postie sqlite3 storage/production.sqlite3 "VACUUM INTO 'storage/backup.sqlite3'"
docker compose cp postie:/rails/storage/backup.sqlite3 .
docker compose exec postie rm storage/backup.sqlite3
```

To restore a backup, put its `.env` back beside `compose.yaml`, and the copy into a new volume:

```sh
docker compose down --volumes # deletes the data of the postie that is here now
docker compose run --rm --no-TTY postie sh -c 'cat > storage/production.sqlite3' < backup.sqlite3
docker compose up --detach --wait
```

## Upgrade

Make a [backup](#backup) first. The only way back to an older version is to restore the backup of that version.

```sh
docker compose pull
docker compose up --detach --wait
```

postie updates its database when it starts. It takes no webhooks until it is back.

`compose.yaml` follows the versions that start with `0`. For a later one, change the number after `postie:` there.

## Develop

You need Chrome, and the Ruby version in `.ruby-version`.

```sh
bin/setup   # prepares everything and runs postie at http://localhost:3000
bin/ci      # runs the style, security and test checks
```

[STYLE.md](STYLE.md) says how postie's code is written. `compose.dev.yaml` has a mock identity provider to try SSO, and `config/deploy.yml` is an example for Kamal. [SECURITY.md](SECURITY.md) says how to report a security problem.

## License

postie is released under the [Apache License 2.0](LICENSE).
