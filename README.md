# postie

## Run postie from the Docker image

postie ships as a Docker image. Build it from this repository:

```sh
docker build --tag postie .
```

Run the image with `docker run`, Docker Compose, or any platform that runs containers. postie reads its settings from environment variables, and an empty variable counts as not set. Keep the values in an env file, such as `postie.env`, and start postie with it:

```sh
docker run --detach --name postie --publish 80:80 --env-file postie.env postie
```

```sh
# postie.env
SECRET_KEY_BASE=...
ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY=...
ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY=...
ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT=...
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

### Required variables

| Variable | Value |
| --- | --- |
| `SECRET_KEY_BASE` | A random secret that signs sessions and links. Print one with `docker run --rm --env SECRET_KEY_BASE_DUMMY=1 postie ./bin/rails secret`. |
| `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY`, `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT` | The keys that encrypt secrets in the database. Print them with `docker run --rm --env SECRET_KEY_BASE_DUMMY=1 postie ./bin/rails db:encryption:init`, and set the three values as variables. Keep them once postie stores data, because postie cannot read that data with other keys. |
| `BASE_URL` | The address people use to reach postie, such as `https://postie.example.com`. Links in mail and the SSO callback use it. |
| `DATABASE_URL`, `CACHE_DATABASE_URL`, `QUEUE_DATABASE_URL`, `CABLE_DATABASE_URL` | PostgreSQL connection URLs for postie's four databases: the data, the cache, the job queue, and Action Cable. CI tests postie on PostgreSQL 16. On every start, postie migrates them, and creates the missing ones when its database user may create databases. Otherwise, create the four databases first, owned by that user. |

### Optional variables

| Variable | Value |
| --- | --- |
| `SOLID_QUEUE_IN_PUMA` | Any value, `false` included, runs background jobs in the web server. Leave it out only when another container runs `./bin/jobs`, because without jobs postie delivers no event and sends no mail. |
| `POSTIE_ADMIN_EMAIL`, `POSTIE_ADMIN_PASSWORD` | The first user, which postie creates when it starts with no user. Set both for the first start, and remove them after it. |
| `SMTP_ADDRESS` | The SMTP server. Mail is off until this is set. |
| `MAILER_FROM_ADDRESS` | The sender of postie's mail. Required with `SMTP_ADDRESS`. |
| `SMTP_PORT` | `587` when not set. Port `465` uses TLS from the start. |
| `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_AUTHENTICATION` | The sign-in for the SMTP server. |
| `OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET` | Sign-in with SSO through an OpenID Connect provider. Set all three. The redirect URI to register is `<BASE_URL>/auth/oidc/callback`. |
| `SCIM_TOKEN` | A random bearer token that turns on SCIM provisioning at `<BASE_URL>/scim/v2`. |
| `RAILS_LOG_LEVEL` | `info` when not set. |
| `RAILS_MAX_THREADS` | Threads per web server process, `3` when not set. |
| `JOB_CONCURRENCY` | Job processes, `1` when not set. |

### Variables the image sets

| Variable | Image value | Meaning |
| --- | --- | --- |
| `LOG_REQUESTS` | `false` | Thruster, the HTTP proxy in front of postie, does not log requests, because the path of a webhook holds a secret token. postie's own log leaves out webhook paths without this variable. |

## Deploy with Kamal

`config/deploy.yml` deploys postie with Kamal. Set your servers, registry, and `BASE_URL` in it. `.kamal/secrets` reads every secret in the required variables from the shell that runs Kamal, so export them before `bin/kamal setup` or `bin/kamal deploy`, or change `.kamal/secrets` to read them from a password manager. For the first start, also set `POSTIE_ADMIN_EMAIL` in `config/deploy.yml` and export `POSTIE_ADMIN_PASSWORD`. kamal-proxy serves HTTPS only when the `proxy` section in `config/deploy.yml` sets `ssl`. The comment above that section lists what HTTPS also needs.

## Develop

`compose.dev.yaml` runs PostgreSQL, and a mock SSO provider on request, for development only. Production never uses it.

```sh
bin/setup   # starts PostgreSQL in Docker, prepares the databases, creates a user, and runs postie at http://localhost:3000
bin/ci      # runs the style, security, and test checks
```
