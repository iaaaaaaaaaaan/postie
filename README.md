# postie

<p align="center">
  <img src="app/assets/images/postie-character.svg" alt="Postie, a mail carrier in a P cap, walking off with a parcel" width="360">
</p>

## Run postie from the Docker image

postie ships as a Docker image that you build from this repository. postie keeps its secrets in Rails credentials, in `config/credentials.yml.enc`, and `RAILS_MASTER_KEY` decrypts them. Its other settings are environment variables. [Empty variables](#empty-variables) shows what an empty one does.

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
| `scim.token` | A random bearer token that turns on SCIM provisioning at `<BASE_URL>/scim/v2`. [Set up SCIM](#set-up-scim) shows the rest. |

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
POSTIE_OWNER_EMAIL=postie-owner@example.com
POSTIE_OWNER_PASSWORD=...
```

The image serves HTTP on port 80. Links in mail and the SSO callback use `BASE_URL`. When `BASE_URL` is an `https` address, put a proxy in front of postie that serves HTTPS for that address and sends the `X-Forwarded-Proto: https` header. Without that header, postie rejects the sign-in form.

### Memory

In [one run](https://github.com/iaaaaaaaaaaan/postie/pull/52#issuecomment-7919788386) of the image, limited to 1 GiB, with jobs in the web server, postie used 317 MiB after 5 minutes idle. While it took a webhook a second for 150 seconds and sent 3 deliveries by mail and a password link to a slow mail server, it used at most 427 MiB, as `docker stats` showed every 3 seconds, and 442 MiB with page cache, the cgroup's `memory.peak`.

postie takes a webhook of up to 25 MiB, and delivers it. [Runs](https://github.com/iaaaaaaaaaaan/postie/pull/67#issuecomment-7939924631) of the image on an arm64 machine with 8 CPUs, limited to 2 GiB without swap, with jobs in the web server and PostgreSQL in a container of its own, sent each webhook to four HTTP endpoints: one flow and one piece of code that pick four values, and one of each that send the event as it is. The most memory went to JSON that is a list of small objects, about 936,000 in 25 MiB: Ruby makes a tree of it in the web server, which reads each webhook, and in the job worker, when code returns the event, about 196 MiB for each webhook of 25 MiB. Nine such webhooks of 25 MiB at once took postie to 1501 to 1958 MiB in [21 runs](https://github.com/iaaaaaaaaaaan/postie/pull/67#issuecomment-7949156425), as `docker stats` counts it, the cgroup's memory without its inactive file cache, sampled every 0.05 to 0.07 seconds, and to 1534 to 1970 MiB with page cache, the cgroup's `memory.peak`. The runs vary, also on one image: the 13 that were the first traffic on a new database spanned all of that range, and six later runs on one database 1653 to 1707 MiB. Nine at once, three of 25 MiB and six of 8 MiB, three rounds in a row, took it to 1614 to 1647 MiB in three runs, and to 1118 and 1150 MiB in two runs with JSON of 203,000 larger items. Every webhook got its 202, every delivery went out, and Linux killed nothing. That holds while Puma reads three webhooks at a time, with its three threads, and postie transforms one large event at a time. Give postie's container at least 2 GiB, and more if you raise `RAILS_MAX_THREADS` or `JOB_CONCURRENCY`. PostgreSQL 16, with its default settings, used at most 704 MiB in the runs that measured it, and 1188 MiB with page cache, which grows with the events that it keeps, so a server that runs both needs that much more for PostgreSQL, and room for its system.

### Large webhooks

postie keeps a webhook body of up to 25 MiB, and answers `413 Content Too Large` to a larger one. It keeps a text or a form as JSON, where a quote or a newline takes two bytes, and transforms that too. A transform has 32 MB for an event of up to 1 MB. A larger event goes to a process of its own, one at a time, also for destinations that take their deliveries in a line, as one with a rate does, and for a check that a person starts from the wire. QuickJS gets 64 MB there, and only what the transform reads of the event: the values that a flow names, and the parts of the event that code reads, and the body of a text webhook, which code gets as `body` whether it reads it or not. A flow that sends the event as it is to an HTTP endpoint or S3 sends the body as it came, at any size, with its spaces, its `1.0` and its keys of the same name. To SQS it sends the JSON that it writes, since a queue takes 1 MiB of that. Code gets an event of up to 8 MB whole when it fits in 64 MB, and a larger one in parts, so code that reads all of a larger event can take longer than the 100 ms of a transform. In parts, QuickJS holds a text that code reads once, in a byte for each character, or in two when the text has one outside Latin-1, and code that lists the keys of an object, as `Object.keys` and spreading do, or returns it changed, reads its long texts. A text of the event that code sends unchanged to an HTTP endpoint or S3 goes out at any size. Code that makes another text as long needs more: in 64 MB, code split a text of up to 12 MiB, and returned a changed one of up to 15 MiB, or 10 and 5 MiB with a character outside Latin-1. A transform that needs more than 64 MB fails with "The event is too large to transform." One that Linux stops because the server ran out of memory fails with "The transform stopped because the server ran out of memory.", and its row on the wire asks for more memory.

Each proxy in front of postie has to let a body of 25 MiB through:

- Thruster, which serves port 80 in the image, takes a body of any size. It ends a request whose headers and body take more than 30 seconds, its `HTTP_READ_TIMEOUT`, so a sender that reaches it directly needs about 7 Mbit/s for 25 MiB.
- kamal-proxy, as `config/deploy.yml` runs it, keeps a request body of up to 1 GB before it passes the request on, and waits 30 seconds for the answer.
- A proxy of your own has to take a body of 25 MiB, and give a sender the time it needs to send one.

### What postie keeps

| What | How long |
| --- | --- |
| Events, each with its deliveries and their tries | 90 days |
| Requests that postie refused | 7 days, and up to the last 200 of each source |
| Changes of the setup | A year, and up to the last 50,000 |

Every hour, postie deletes what is older. An event goes after 90 days also when it never went out, such as one that waits behind a paused connection. The link to it in an old message then leads to a page that says so. The setup stays, and so does what postie knows of a thread or an issue that later events join.

### Create the owner

postie creates the owner from `POSTIE_OWNER_EMAIL` and `POSTIE_OWNER_PASSWORD` when it initializes its databases, at its first start. A later start does not create it. When only one variable is set, a value is invalid, or the address is a user's, the first start stops with a message.

The owner is an account, not a person. With SSO on, it alone signs in with an email address and a password, also while the identity provider is down, and it alone adds, deactivates and reactivates users. Without SSO, every user does both. SSO and SCIM never see the owner, and nobody can deactivate it. Each sign-in to it sends a mail to its address.

- Give it a group mailbox, such as `postie-owner@example.com`, with a few people in it and no mail from outside your company. Whoever reads the mailbox can set the owner's password. When one of them leaves, take them out of the group and set a new password. Nothing in postie has to change.
- Keep the password in your team's password vault.
- The change log names the owner, not the person who used it. The sign-in mails and the group tell who that was.

When the password is lost, print a password link with `docker exec postie ./bin/rails users:password_link EMAIL=postie-owner@example.com`, and open it at your `BASE_URL`. When the mailbox is lost, give the owner another address with `docker exec postie ./bin/rails users:owner_email EMAIL=new-owner@example.com`.

To create the owner after the first start, also when SCIM has added users, add both variables to `postie.env`, with an address that no user has. Start postie again if it stopped, and create the owner in the running container:

```sh
docker exec --env-file postie.env postie ./bin/rails db:seed
```

### Set up SSO

postie signs people in through one identity provider that follows OpenID Connect, such as Okta, Microsoft Entra ID, or authentik. Register postie there as a web app with the authorization code flow, a client secret, and the scopes `openid`, `email` and `profile`. Give the identity provider two addresses:

- The redirect URI: `<BASE_URL>/auth/oidc/callback`.
- The address of postie's tile on the identity provider's dashboard: `<BASE_URL>/auth/oidc/initiate`. A click on the tile signs the person in to postie, with no sign-in page. Without JavaScript in the browser, they click **Sign in with SSO** once.

Then set `OIDC_ISSUER` to the identity provider's issuer, exactly as the `issuer` field of its `.well-known/openid-configuration` document gives it. Set `OIDC_CLIENT_ID` to the client ID, and `oidc.client_secret` in the credentials to the client secret.

A person's first sign-in finds their user by the email address that the identity provider sends, unless the identity provider sends `email_verified: false` for that address. Each sign-in also takes the `name` that the identity provider sends, and postie calls the person by it with their email address, since two people can have one name: under it in **Users**, on the account page and on that of the handles, and after it everywhere else. The navigation shows a person their own name alone. A sign-in without a `name` keeps the last one.

In authentik, for example, the values go in these places:

1. In the admin interface, go to **Applications** > **Applications**, click **New Application**, and choose the provider type **OAuth2/OpenID Connect**.
2. In the application, set **Launch URL** to the address of the tile.
3. In the provider, add the redirect URI as a **Strict** redirect URI.
4. In the provider, under **Advanced protocol settings**, replace the default `email` scope mapping with your own, as authentik's guide **Verify email addresses** shows. From version 2025.10 on, the default mapping sends `email_verified: false`. Without your own mapping, postie refuses every first sign-in.
5. Set `OIDC_ISSUER` to `https://<authentik host>/application/o/<application slug>/`, with the slash at the end. Set `OIDC_CLIENT_ID` to the provider's **Client ID**, and `oidc.client_secret` to its **Client Secret**.

Other identity providers have the same settings under their own names.

A link to the tile address that names another identity provider in its `iss` gets the sign-in page. A person who is signed in already goes to the wire.

### Set up SCIM

With SCIM 2.0, your identity provider adds the people who use postie, changes their email addresses, and deactivates them when they leave. Put a random token, such as the output of `openssl rand -hex 32`, in `scim.token` in the credentials. Give the identity provider the address `<BASE_URL>/scim/v2`, and the token as the bearer token. It has to send a person's email address as the `userName`, because postie refuses any other `userName`.

postie takes only the `userName` and `active` of a user, and it has no groups. When the identity provider deletes a user, postie deactivates them. postie sends no mail to a user that SCIM adds: they sign in with SSO, or, without SSO, set a password with **Forgot password?**.

In authentik, for example, the values go in these places:

1. Under **Customization** > **Property Mappings**, create a **SCIM Provider Mapping**. Copy the expression of **authentik default SCIM Mapping: User** into it, and change `request.user.username` to `request.user.email`.
2. Under **Applications** > **Providers**, create a **SCIM Provider** with the address and the token. Replace the default user property mapping with yours.
3. In postie's application, bind the application to the group of the people who use postie. Then add the provider under **Backchannel Providers**. Without a binding, authentik sends all of its users.

When you deactivate a person in authentik, postie deactivates them at once. When you add a person to the group or take them out of it, postie hears of it at the next full sync, which authentik runs every 4 hours. Each full sync also warns that postie takes no groups. The users still come.

In Okta, use an app for SCIM beside the one for SSO, such as **SCIM 2.0 Test App (Header Auth)**. Set its username format to the email address, and leave **Import Groups** off. postie takes the token only in the header `Authorization: Bearer <token>`, so where Okta asks for the whole value of that header, enter `Bearer <token>`. Under **Provisioning** > **To App**, enable **Create Users**, **Update User Attributes**, and **Deactivate Users**.

postie keeps SCIM requests out of its log, so the reason for a refusal is only at the identity provider. If a proxy in front of postie logs requests, its log has email addresses, because identity providers look for a user with the `userName` in the URL.

### Required variables

| Variable | Value |
| --- | --- |
| `RAILS_MASTER_KEY` | The content of `config/master.key`, which decrypts the credentials. |
| `BASE_URL` | The address people use to reach postie, such as `https://postie.example.com`. Links in mail and the SSO callback use it. |
| `DATABASE_URL`, `CACHE_DATABASE_URL`, `QUEUE_DATABASE_URL`, `CABLE_DATABASE_URL` | PostgreSQL connection URLs for postie's four databases: the data, the cache, the job queue, and Action Cable. CI tests postie on PostgreSQL 16. On every start, postie migrates them, and creates the missing ones when its database user may create databases. Otherwise, create the four databases first, owned by that user. |

### Optional variables

| Variable | Value |
| --- | --- |
| `SOLID_QUEUE_IN_PUMA` | Any value, `false` and an empty one included, runs background jobs in the web server. Leave it out only when another container runs `./bin/jobs`, because without jobs postie delivers no event, watches no URL, and sends no mail. |
| `POSTIE_OWNER_EMAIL`, `POSTIE_OWNER_PASSWORD` | The owner, which postie creates when it initializes its databases. Set both for the first start, and remove them after it. [Create the owner](#create-the-owner) says what the owner is, and how to create it later. |
| `SMTP_ADDRESS` | The SMTP server. Mail is off until this is set. |
| `MAILER_FROM_ADDRESS` | The sender of postie's mail. Required with `SMTP_ADDRESS`. |
| `SMTP_PORT` | `587` when not set. Port `465` uses TLS from the start. |
| `SMTP_AUTHENTICATION` | How postie signs in to the SMTP server with `smtp.user_name` and `smtp.password`, such as `plain` or `login`. |
| `OIDC_ISSUER`, `OIDC_CLIENT_ID` | Sign-in with SSO through an OpenID Connect provider. Set both, and `oidc.client_secret` in the credentials. [Set up SSO](#set-up-sso) gives the two addresses to register at the identity provider. With SSO on, everyone but [the owner](#create-the-owner) signs in with SSO alone. postie refuses their password, sends them no password link, and ends their password sessions, and a sign-in with SSO removes the password that they had. When SSO is off again, they set a new password with **Forgot password?**. |
| `RAILS_LOG_LEVEL` | `info` when not set. |
| `RAILS_MAX_THREADS` | Threads per web server process, `3` when not set. |
| `JOB_CONCURRENCY` | Job processes, `1` when not set. |
| `http_proxy`, `no_proxy` | An HTTP proxy for the requests that postie sends, such as deliveries and watched URLs, and the hosts that go around it. postie sends no request to the metadata service of a cloud, such as `169.254.169.254`. Behind a proxy, postie still refuses a URL whose host is such an address, but the proxy looks up and connects to a name, so the proxy has to refuse a name that leads to one. |

### Empty variables

A line such as `SMTP_ADDRESS=` in an env file, and a Kamal secret that reads a shell variable you have not set, give postie an empty value. postie takes an empty value as not set in the variables that it reads itself: `BASE_URL`, `POSTIE_OWNER_EMAIL`, `POSTIE_OWNER_PASSWORD`, `SMTP_ADDRESS`, `MAILER_FROM_ADDRESS`, `SMTP_PORT`, `SMTP_AUTHENTICATION`, `OIDC_ISSUER`, and `OIDC_CLIENT_ID`. Rails, Puma, Solid Queue, Thruster, and Ruby read the other variables as they are:

| Variable | An empty value |
| --- | --- |
| `RAILS_MASTER_KEY`, `POSTIE_DATABASE_PASSWORD`, `http_proxy`, `no_proxy` | Counts as not set. |
| `PORT` | Changes nothing, because Thruster sets the port of the web server. |
| `DATABASE_URL`, `CACHE_DATABASE_URL`, `QUEUE_DATABASE_URL`, `CABLE_DATABASE_URL`, `RAILS_LOG_LEVEL`, `RAILS_MAX_THREADS`, `PIDFILE` | postie does not start. |
| `JOB_CONCURRENCY` | The jobs do not start. With `SOLID_QUEUE_IN_PUMA`, the web server then stops too, a few seconds after it starts. |
| `SOLID_QUEUE_IN_PUMA` | Runs the jobs in the web server, as any value does. |
| `LOG_REQUESTS` | Turns on Thruster's request log, which holds the secret tokens in the paths of webhooks and password links. Leave it out, or set `false`. |
| `SECRET_KEY_BASE_DUMMY` | Makes Rails sign cookies with the key in the image's `tmp/local_secret.txt` instead of `secret_key_base` in the credentials. Anyone who has the image has that key. Set this variable only to build the image. |

### Variables the image sets

| Variable | Image value | Meaning |
| --- | --- | --- |
| `LOG_REQUESTS` | `false` | Thruster, the HTTP proxy in front of postie, does not log requests, because the path of a webhook holds a secret token. postie's own log leaves out webhook paths without this variable. An empty value turns Thruster's log on, so leave it out or set `false`. |

## Deploy with Kamal

`config/deploy.yml` deploys postie with Kamal. Set your servers, registry, and `BASE_URL` in it. Make your credentials as [Make your credentials](#make-your-credentials) shows, and commit `config/credentials.yml.enc`, because Kamal builds the image from a Git clone of your repository. `.kamal/secrets` reads `RAILS_MASTER_KEY` from `config/master.key`, and the four database URLs from the shell that runs Kamal. Export the URLs before `bin/kamal setup` or `bin/kamal deploy`, or change `.kamal/secrets` to read them from a password manager. kamal-proxy serves HTTPS only when the `proxy` section in `config/deploy.yml` sets `ssl`. The comment above that section lists what HTTPS also needs. `config/deploy.yml` builds the image for amd64; for an arm64 server, set `arch: arm64` under `builder` there.

For the owner, set `POSTIE_OWNER_EMAIL` in `config/deploy.yml`, uncomment `POSTIE_OWNER_PASSWORD` in `config/deploy.yml` and `.kamal/secrets`, and export it. postie creates the owner when the first deploy initializes its databases. To create the owner later, set the variables in the same way, and run `bin/kamal deploy`, which passes them to the container. Then create the owner in the running container:

```sh
bin/kamal app exec --primary --reuse "bin/rails db:seed"
```

## Develop

`compose.dev.yaml` runs PostgreSQL, and a mock SSO provider on request, for development only. Production never uses it. `bin/setup` needs Docker.

```sh
bin/setup   # starts PostgreSQL in Docker, prepares the databases, creates a user, and runs postie at http://localhost:3000
bin/ci      # runs the style, security, and test checks
```

`bin/rails test test/load/burst.rb` sends up to 100 webhooks a second to a postie in production mode, and prints how long the answers and the messages take. `bin/ci` leaves it out, because it takes minutes and its times depend on the computer. So it does with the other files in `test/load`, which you also run one by one, by name: `kill.rb`, `database_outage.rb`, `slow_destination.rb` and `refused_bodies.rb`. The last two fail today. postie sends 3 messages at once, so a slow destination holds up all others, and it holds large refused webhooks in memory more than once, which takes more than its 2 GiB.

To try SSO, start the mock provider, and postie with its address:

```sh
docker compose --file compose.dev.yaml up --detach --wait oidc
OIDC_ISSUER=http://127.0.0.1:5556/okta OIDC_CLIENT_ID=postie OIDC_CLIENT_SECRET=postie-development bin/dev
```

At http://localhost:3000, sign in as the owner, `admin@example.com`, and add `ada@example.com`. Then sign out, and sign in with SSO as Ada.
