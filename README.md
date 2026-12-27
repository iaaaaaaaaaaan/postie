# postie

<p align="center">
  <img src="app/assets/images/postie-character.svg" alt="Postie, a mail carrier in a P cap, walking off with a parcel" width="360">
</p>

postie turns webhooks into messages. A service such as GitHub sends its webhooks to postie, and postie sends messages about them to Slack, Discord or an HTTP endpoint. You choose in the browser which events become messages and what the messages say, without code. You run postie on your own server.

## What postie works with

| What | Checked with |
| --- | --- |
| GitHub | The webhooks of a real repository, passed on by the GitHub CLI |
| Slack, Discord | A real channel of each |
| Amazon SNS | The message formats in [AWS's documentation](https://docs.aws.amazon.com/sns/latest/dg/sns-message-and-json-formats.html), not an AWS account. postie does not check the signature of a message yet. |
| Other senders of webhooks | The examples and libraries of [Standard Webhooks](https://github.com/standard-webhooks/standard-webhooks/blob/main/spec/standard-webhooks.md). postie checks a signature only in that form. |
| SSO with OpenID Connect, SCIM 2.0 | authentik 2026.11, and no other identity provider |

## Install

You need Docker, a PostgreSQL 16 server, and at least 2 GB of memory for postie.

1. Get postie and build its image:

   ```sh
   git clone https://github.com/iaaaaaaaaaaan/postie.git
   cd postie
   docker build --tag postie .
   ```

2. Write new secrets to a file outside the repository:

   ```sh
   echo "secret_key_base: $(docker run --rm postie ./bin/rails secret)" > ~/postie-credentials.yml
   docker run --rm postie ./bin/rails db:encryption:init | tail -n 4 >> ~/postie-credentials.yml
   ```

   For mail, SSO or SCIM, add their [credentials](#credentials) to the file.

3. Encrypt the file, delete it, and build the image again with your credentials in it:

   ```sh
   docker run --name postie-credentials --interactive --env VISUAL="cp /dev/stdin" --env SECRET_KEY_BASE_DUMMY=1 postie \
     sh -c "rm config/credentials.yml.enc && ./bin/rails credentials:edit" < ~/postie-credentials.yml
   docker cp postie-credentials:/rails/config/credentials.yml.enc config/credentials.yml.enc
   docker cp postie-credentials:/rails/config/master.key config/master.key
   docker rm postie-credentials
   rm ~/postie-credentials.yml
   docker build --tag postie .
   ```

   `config/master.key` decrypts the credentials. Keep it secret. Git and the image leave it out.

4. Write your [settings](#settings) to a file named `.env`:

   ```sh
   RAILS_MASTER_KEY=<the content of config/master.key>
   BASE_URL=https://postie.example.com
   DATABASE_URL=postgres://postie:password@db.example.com/postie_production
   CACHE_DATABASE_URL=postgres://postie:password@db.example.com/postie_production_cache
   QUEUE_DATABASE_URL=postgres://postie:password@db.example.com/postie_production_queue
   CABLE_DATABASE_URL=postgres://postie:password@db.example.com/postie_production_cable
   SOLID_QUEUE_IN_PUMA=true
   POSTIE_OWNER_EMAIL=postie-owner@example.com
   POSTIE_OWNER_PASSWORD=<at least 12 characters>
   ```

   postie creates the four databases when its database user may do so. Otherwise, create them first. In a container, `localhost` is the container itself, so give the database server another name or address.

5. Start postie:

   ```sh
   docker run --detach --name postie --restart unless-stopped --publish 80:80 --env-file .env postie
   ```

   After a change of `.env` or of the image, run `docker stop postie && docker rm postie`, and start postie again.

6. Open `BASE_URL` and sign in as the owner. If postie could not create the owner, `docker logs postie` says why.

postie serves HTTP on port 80. For an `https` address, put a proxy in front of it that sends the `X-Forwarded-Proto: https` header, and lets through WebSocket connections and webhooks of up to 25 MiB.

### The owner

The first start creates the owner from `POSTIE_OWNER_EMAIL` and `POSTIE_OWNER_PASSWORD`. It is an account for the people who run postie. Give it a group mailbox, and choose with care who reads it: they can set its password.

```sh
# Create the owner later, when .env had no owner at the first start:
docker exec --env-file .env postie ./bin/rails db:seed

# Print a link that sets a new password, also for any other user. Open it at your BASE_URL:
docker exec postie ./bin/rails users:password_link EMAIL=postie-owner@example.com

# Give the owner another email address:
docker exec postie ./bin/rails users:owner_email EMAIL=new-owner@example.com
```

## Settings

| Variable | Value |
| --- | --- |
| `RAILS_MASTER_KEY` | Required. The content of `config/master.key`. |
| `BASE_URL` | Required. The address at which people open postie. |
| `DATABASE_URL`, `CACHE_DATABASE_URL`, `QUEUE_DATABASE_URL`, `CABLE_DATABASE_URL` | Required. The URLs of the four PostgreSQL databases. |
| `SOLID_QUEUE_IN_PUMA` | `true` runs the background jobs, which send every message and mail, in this container. Leave it out only when another container runs `./bin/jobs`. |
| `POSTIE_OWNER_EMAIL`, `POSTIE_OWNER_PASSWORD` | [The owner](#the-owner). postie needs them only to create it. |
| `SMTP_ADDRESS`, `MAILER_FROM_ADDRESS` | Your mail server, and the sender of postie's mail. Without them, postie sends no mail, such as a password link. |
| `SMTP_PORT` | `587` by default. `465` uses TLS from the start. |
| `SMTP_AUTHENTICATION` | `plain` by default, or another way to sign in to your mail server, such as `login`. |
| `OIDC_ISSUER`, `OIDC_CLIENT_ID` | [Sign-in with SSO](#sso). |
| `RAILS_LOG_LEVEL` | `info` by default. |
| `RAILS_MAX_THREADS` | Threads of the web server, `3` by default. |
| `JOB_CONCURRENCY` | Processes for background jobs, `1` by default. |
| `http_proxy`, `no_proxy` | An HTTP proxy for the requests that postie sends, and the hosts that go around it. |

### Credentials

Passwords and tokens are in `config/credentials.yml.enc`, which is encrypted:

```yaml
secret_key_base: <from step 2 of Install>
active_record_encryption: <from step 2 of Install>
smtp:
  user_name: <for your mail server>
  password: <for your mail server>
oidc:
  client_secret: <for SSO>
scim:
  token: <for SCIM>
```

To change them, print them to a file and edit it:

```sh
docker exec postie ./bin/rails credentials:show > ~/postie-credentials.yml
```

Then repeat step 3 of [Install](#install). It makes a new `config/master.key`, so change `RAILS_MASTER_KEY` in `.env` too, and start postie again as in step 5.

## SSO

People can sign in through any identity provider that follows OpenID Connect.

1. At your identity provider, add postie as a web app with the authorization code flow, a client secret, and the scopes `openid`, `email` and `profile`. The redirect URI is `<BASE_URL>/auth/oidc/callback`. For a link to postie on the provider's dashboard, use `<BASE_URL>/auth/oidc/initiate`.
2. Set `OIDC_ISSUER` to the `issuer` in the provider's `.well-known/openid-configuration`, exactly as it is there. Set `OIDC_CLIENT_ID`, and `oidc.client_secret` in the [credentials](#credentials).

A person can sign in once the owner or SCIM has added a user with their email address. With SSO on, only [the owner](#the-owner) signs in with a password and adds or deactivates users.

In authentik, for example:

1. Add an application with the provider type **OAuth2/OpenID Connect**, the redirect URI as **Strict**, and the dashboard link as **Launch URL**.
2. Replace the provider's default `email` scope mapping, as [authentik's guide](https://docs.goauthentik.io/add-secure-apps/providers/oauth2/verify-email-address/) shows. The default says that no address is verified, and postie refuses such a first sign-in.
3. Set `OIDC_ISSUER` to `https://<authentik host>/application/o/<application slug>/`, with the slash at the end.

## SCIM

An identity provider that follows SCIM 2.0 can add the people who use postie, and deactivate them when they leave. Put a random token, such as the output of `openssl rand -hex 32`, into `scim.token` in the [credentials](#credentials). Give the provider the address `<BASE_URL>/scim/v2` and the token as a bearer token. The `userName` of each person has to be their email address. postie has no groups.

In authentik, for example:

1. Create a **SCIM Provider Mapping** with the expression of **authentik default SCIM Mapping: User**, and change `request.user.username` in it to `request.user.email`.
2. Create a **SCIM Provider** with the address, the token, and your mapping in place of the default user mapping.
3. Bind postie's application to the group of the people who use postie. Without a binding, authentik sends all of its users.
4. Add the SCIM provider to the application under **Backchannel Providers**.

Deactivating a person in authentik takes effect at once. A change of the group waits for authentik's next full sync.

## Backup and upgrade

Back up `config/master.key`, `config/credentials.yml.enc` and the database of `DATABASE_URL`. Without the two files, nobody can read the secrets in the database. The other three databases need no backup.

```sh
docker exec postie sh -c 'pg_dump "$DATABASE_URL"' > ~/postie.sql
```

To restore the backup, put the two files back and build the image. Load the database into an empty one, before postie starts on it:

```sh
docker run --rm --env-file .env postie ./bin/rails db:create
docker run --rm --interactive --env-file .env postie sh -c 'psql "$DATABASE_URL"' < ~/postie.sql
```

PostgreSQL 16 prints an error about `transaction_timeout`, which does no harm. Then start postie as in step 5 of [Install](#install).

postie deletes events after 90 days, refused webhooks after 7 days, and its change log after a year.

To upgrade, make a backup and build the new version. Then start postie again as in step 5 of [Install](#install). postie updates its databases when it starts.

```sh
git pull --no-rebase
docker build --tag postie .
docker stop postie && docker rm postie
```

## Deploy with Kamal

`config/deploy.yml` deploys postie with Kamal instead of steps 4 and 5 of [Install](#install).

1. Set your servers, registry and `BASE_URL` in `config/deploy.yml`. For HTTPS, read the comment above `proxy` there.
2. Uncomment `POSTIE_OWNER_EMAIL` and `POSTIE_OWNER_PASSWORD` there, and `POSTIE_OWNER_PASSWORD` in `.kamal/secrets`.
3. Commit `config/deploy.yml`, `.kamal/secrets` and `config/credentials.yml.enc`, because Kamal builds the image from your last commit.
4. Export the four database URLs and `POSTIE_OWNER_PASSWORD` in your shell, and run `bin/kamal setup`. To upgrade postie later, run `git pull --no-rebase` and `bin/kamal deploy`.

## Develop

You need Docker, Chrome, and the Ruby version in `.ruby-version`.

```sh
bin/setup   # prepares everything and runs postie at http://localhost:3000
bin/ci      # runs the style, security and test checks
```

[STYLE.md](STYLE.md) says how postie's code is written. `compose.dev.yaml` has the PostgreSQL of development, and a mock identity provider to try SSO.

## License

postie is released under the [Apache License 2.0](LICENSE).
