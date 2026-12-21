# postie

<p align="center">
  <img src="app/assets/images/postie-character.svg" alt="Postie, a mail carrier in a P cap, walking off with a parcel" width="360">
</p>

## Run postie from the Docker image

postie ships as a Docker image that you build from this repository. postie keeps its secrets in Rails credentials, in `config/credentials.yml.enc`, and `RAILS_MASTER_KEY` decrypts them. Its other settings are environment variables, and an empty variable counts as not set.

### Make your credentials

The `config/credentials.yml.enc` in this repository is encrypted with a key that only the postie maintainers have, so replace it with your own. The image has Rails but no text editor. You write the credentials in a file on your computer, and Rails encrypts the file in a container.

1. Build the image:

   ```sh
   docker build --tag postie .
   ```

2. Print a `secret_key_base` and the Active Record encryption keys:

   ```sh
   docker run --rm postie ./bin/rails secret
   docker run --rm postie ./bin/rails db:encryption:init
   ```

3. Write them to a file outside this repository, such as `~/postie-credentials.yml`. Add the entries from the table below that you use.

   ```yaml
   secret_key_base: <the output of bin/rails secret>
   active_record_encryption:
     primary_key: <from bin/rails db:encryption:init>
     deterministic_key: <from bin/rails db:encryption:init>
     key_derivation_salt: <from bin/rails db:encryption:init>
   ```

4. Encrypt the file into `config/credentials.yml.enc` with a new key in `config/master.key`, then delete the file:

   ```sh
   docker run --name postie-credentials --interactive --env VISUAL="cp /dev/stdin" --env SECRET_KEY_BASE_DUMMY=1 postie \
     sh -c "rm config/credentials.yml.enc && ./bin/rails credentials:edit" < ~/postie-credentials.yml
   docker cp postie-credentials:/rails/config/master.key config/master.key
   docker cp postie-credentials:/rails/config/credentials.yml.enc config/credentials.yml.enc
   docker rm postie-credentials
   rm ~/postie-credentials.yml
   ```

5. Build the image again, so that it holds your credentials:

   ```sh
   docker build --tag postie .
   ```

Keep `config/master.key` secret. Git and the image leave it out.

To change the credentials, print them to the file, change the file, and repeat steps 4 and 5. Step 4 makes a new `config/master.key`, so give postie its new value.

```sh
docker run --rm --env RAILS_MASTER_KEY="$(cat config/master.key)" --env SECRET_KEY_BASE_DUMMY=1 postie ./bin/rails credentials:show > ~/postie-credentials.yml
```

| Credential | Value |
| --- | --- |
| `secret_key_base` | Required. A random secret that signs sessions and links. |
| `active_record_encryption` | Required. The `primary_key`, `deterministic_key`, and `key_derivation_salt` that encrypt secrets in the database. If postie already stores data, use the three values that encrypted it, such as the values of the `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY`, and `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT` variables of an earlier postie. postie cannot read that data with other keys. Without the keys, postie starts, but each request that reads or writes an encrypted value fails, such as a webhook. |
| `smtp.user_name`, `smtp.password` | The sign-in for the SMTP server. |
| `oidc.client_secret` | The client secret for sign-in with SSO. Required with `OIDC_ISSUER`. |
| `action_mailbox` | The password or the key of what brings the mail for sources. Required with `INBOUND_MAIL_INGRESS`. [Receive mail](#receive-mail) says which one. |
| `scim.token` | A random bearer token that turns on SCIM provisioning at `<BASE_URL>/scim/v2`. |

### Start postie

Keep the environment variables in an env file, such as `postie.env`, and start postie with it:

```sh
docker run --detach --name postie --publish 80:80 --env-file postie.env postie
```

```sh
# postie.env
RAILS_MASTER_KEY=...
BASE_URL=https://postie.example.com
DATABASE_URL=postgres://postie:password@db.example.com/postie_production
CACHE_DATABASE_URL=postgres://postie:password@db.example.com/postie_production_cache
QUEUE_DATABASE_URL=postgres://postie:password@db.example.com/postie_production_queue
CABLE_DATABASE_URL=postgres://postie:password@db.example.com/postie_production_cable
SOLID_QUEUE_IN_PUMA=true
POSTIE_ADMIN_EMAIL=admin@example.com
POSTIE_ADMIN_PASSWORD=...
```

The image serves HTTP on port 80. Links in mail and the SSO callback use `BASE_URL`. When `BASE_URL` is an `https` address, put a proxy in front of postie that serves HTTPS for that address and sends the `X-Forwarded-Proto: https` header. Without that header, postie rejects the sign-in form.

### Create the first user

postie creates the first user from `POSTIE_ADMIN_EMAIL` and `POSTIE_ADMIN_PASSWORD` when it initializes its databases, at its first start. A later start does not create the user. When only one variable is set, or a value is invalid, the first start stops with a message.

To create the first user after the first start, add both variables to `postie.env`. Start postie again if it stopped, and create the user in the running container:

```sh
docker exec --env-file postie.env postie ./bin/rails db:seed
```

### Receive mail

A source can get its events by mail, from a service that cannot send a webhook. Each such source has an address of its own, such as `k3v9…@in.example.com`. postie is no mail server, so something else takes the mail for the domain and passes it on to postie over HTTPS. Until you set that up, postie gives no source an address, and says so on the page.

1. Choose a domain that gets mail for postie and for nothing else, such as `in.example.com`.

2. Choose what takes its mail, a mail service or a mail server of your own, and point the MX record of the domain at it. Make it take mail for every address of the domain, and give each mail to this URL, under your `BASE_URL`:

   | `INBOUND_MAIL_INGRESS` | URL | Credential |
   | --- | --- | --- |
   | `relay`, for your own mail server | `/rails/action_mailbox/relay/inbound_emails` | `action_mailbox.ingress_password` |
   | `mailgun` | `/rails/action_mailbox/mailgun/inbound_emails/mime`, as the forward of a route | `action_mailbox.mailgun_signing_key`, which Mailgun gives you |
   | `mandrill` | `/rails/action_mailbox/mandrill/inbound_emails` | `action_mailbox.mandrill_api_key`, which Mandrill gives you |
   | `postmark` | `/rails/action_mailbox/postmark/inbound_emails`, with the raw email content in the JSON payload | `action_mailbox.ingress_password` |
   | `sendgrid` | `/rails/action_mailbox/sendgrid/inbound_emails`, with the raw, full MIME message | `action_mailbox.ingress_password` |

   You make up the `ingress_password` yourself. The user name for it is `actionmailbox`, so a service gets a URL such as `https://actionmailbox:<password>@postie.example.com/rails/action_mailbox/postmark/inbound_emails`.

3. Add the credential to the file of [Make your credentials](#make-your-credentials), and repeat steps 4 and 5 there:

   ```yaml
   action_mailbox:
     ingress_password: <a long random password>
   ```

4. Add both variables to `postie.env`, and start postie again:

   ```sh
   INBOUND_MAIL_DOMAIN=in.example.com
   INBOUND_MAIL_INGRESS=relay
   ```

5. In postie, make a source **By mail**, and send a mail to its address from your own mailbox. The page of the source says when a mail came.

With Postfix as your own mail server, add this to `main.cf`:

```
relay_domains = in.example.com
transport_maps = inline:{ in.example.com=postie: }
postie_destination_recipient_limit = 1
```

Add this to `master.cf`. The flag `O` tells postie which address the mail came to, also when the mail does not name it. The `2` is how many mails Postfix passes on at once. Keep it below the threads of postie's web server, so that many mails do not keep people and webhooks waiting.

```
postie unix - n n - 2 pipe
  flags=O user=postie argv=/usr/local/bin/to-postie
```

Write `/usr/local/bin/to-postie`, and make it executable. The exit status 75 makes Postfix try again later when postie does not answer.

```sh
#!/bin/sh
curl --silent --show-error --fail --max-time 60 --config /usr/local/etc/to-postie.conf \
  --header "Content-Type: message/rfc822" --data-binary @- \
  https://postie.example.com/rails/action_mailbox/relay/inbound_emails || exit 75
```

Write `/usr/local/etc/to-postie.conf`, which only a new system user `postie` can read, and reload Postfix:

```sh
useradd --system postie
install -m 600 -o postie /dev/null /usr/local/etc/to-postie.conf
echo 'user = "actionmailbox:<the password in your credentials>"' > /usr/local/etc/to-postie.conf
postfix reload
```

An event of a mail has the headers, the sender, the recipients, the subject, the text and the HTML, and the name, the type and the size of each attached file. It has the first 512 KiB of a longer text, and of longer HTML. postie keeps neither the mail nor the files. It refuses a mail over 10 MiB, one with more than 500 parts or with over 128 KiB of headers in its parts, one that takes over 5 seconds to read, an automatic answer such as an out-of-office note, and its own mail. The page of the source shows what it refused, for 7 days, and nobody else is told.

- The address of a source is a secret, because anyone who has it can send events. postie does not log it, and an event says `hidden` in its place. The log of your mail server has it.
- postie does not learn from Mandrill which address a mail came to. A mail through it must name the address in its `To` or `Cc`, or postie drops it.

### Required variables

| Variable | Value |
| --- | --- |
| `RAILS_MASTER_KEY` | The content of `config/master.key`, which decrypts the credentials. |
| `BASE_URL` | The address people use to reach postie, such as `https://postie.example.com`. Links in mail and the SSO callback use it. |
| `DATABASE_URL`, `CACHE_DATABASE_URL`, `QUEUE_DATABASE_URL`, `CABLE_DATABASE_URL` | PostgreSQL connection URLs for postie's four databases: the data, the cache, the job queue, and Action Cable. CI tests postie on PostgreSQL 16. On every start, postie migrates them, and creates the missing ones when its database user may create databases. Otherwise, create the four databases first, owned by that user. |

### Optional variables

| Variable | Value |
| --- | --- |
| `SOLID_QUEUE_IN_PUMA` | Any value, `false` included, runs background jobs in the web server. Leave it out only when another container runs `./bin/jobs`, because without jobs postie delivers no event, watches no URL, and sends no mail. |
| `POSTIE_ADMIN_EMAIL`, `POSTIE_ADMIN_PASSWORD` | The first user, which postie creates when it initializes its databases. Set both for the first start, and remove them after it. [Create the first user](#create-the-first-user) shows how to create it later. |
| `SMTP_ADDRESS` | The SMTP server. Mail is off until this is set. |
| `MAILER_FROM_ADDRESS` | The sender of postie's mail. Required with `SMTP_ADDRESS`. |
| `SMTP_PORT` | `587` when not set. Port `465` uses TLS from the start. |
| `SMTP_AUTHENTICATION` | How postie signs in to the SMTP server with `smtp.user_name` and `smtp.password`, such as `plain` or `login`. |
| `INBOUND_MAIL_INGRESS`, `INBOUND_MAIL_DOMAIN` | What brings the mail for sources, and the domain of their addresses. Set both, and a credential. [Receive mail](#receive-mail) shows each step. |
| `OIDC_ISSUER`, `OIDC_CLIENT_ID` | Sign-in with SSO through an OpenID Connect provider. Set both, and `oidc.client_secret` in the credentials. The redirect URI to register is `<BASE_URL>/auth/oidc/callback`. |
| `RAILS_LOG_LEVEL` | `info` when not set. |
| `RAILS_MAX_THREADS` | Threads per web server process, `3` when not set. |
| `JOB_CONCURRENCY` | Job processes, `1` when not set. |
| `http_proxy`, `no_proxy` | An HTTP proxy for the requests that postie sends, such as deliveries and watched URLs, and the hosts that go around it. postie sends no request to the metadata service of a cloud, such as `169.254.169.254`. Behind a proxy, postie still refuses a URL whose host is such an address, but the proxy looks up and connects to a name, so the proxy has to refuse a name that leads to one. |

### Variables the image sets

| Variable | Image value | Meaning |
| --- | --- | --- |
| `LOG_REQUESTS` | `false` | Thruster, the HTTP proxy in front of postie, does not log requests, because the path of a webhook holds a secret token. postie's own log leaves out webhook paths without this variable. |

## Deploy with Kamal

`config/deploy.yml` deploys postie with Kamal. Set your servers, registry, and `BASE_URL` in it. Make your credentials as [Make your credentials](#make-your-credentials) shows, and commit `config/credentials.yml.enc`, because Kamal builds the image from a Git clone of your repository. `.kamal/secrets` reads `RAILS_MASTER_KEY` from `config/master.key`, and the four database URLs from the shell that runs Kamal. Export the URLs before `bin/kamal setup` or `bin/kamal deploy`, or change `.kamal/secrets` to read them from a password manager. kamal-proxy serves HTTPS only when the `proxy` section in `config/deploy.yml` sets `ssl`. The comment above that section lists what HTTPS also needs.

For the first user, set `POSTIE_ADMIN_EMAIL` in `config/deploy.yml`, uncomment `POSTIE_ADMIN_PASSWORD` in `config/deploy.yml` and `.kamal/secrets`, and export it. postie creates the user when the first deploy initializes its databases. To create the user later, set the variables in the same way, and run `bin/kamal deploy`, which passes them to the container. Then create the user in the running container:

```sh
bin/kamal app exec --primary --reuse "bin/rails db:seed"
```

## Develop

`compose.dev.yaml` runs PostgreSQL, and a mock SSO provider on request, for development only. Production never uses it. `bin/setup` needs Docker, pnpm, and the Node.js version in `.node-version`. It installs the CSS linter with pnpm.

```sh
bin/setup   # starts PostgreSQL in Docker, prepares the databases, creates a user, and runs postie at http://localhost:3000
bin/ci      # runs the style, security, and test checks
```
