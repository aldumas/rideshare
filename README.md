[![CircleCI](https://circleci.com/gh/andyatkinson/rideshare.svg?style=svg)](https://circleci.com/gh/andyatkinson/rideshare)

# 📚 High Performance PostgreSQL for Rails
Rideshare is the Rails application supporting the book "High Performance PostgreSQL for Rails" <http://pragprog.com/titles/aapsql>, published by Pragmatic Programmers in 2024. 

# Installation
Prepare your development machine.

NOTE: For 2026, there is now a [Docker Dev Env method](#docker-dev-env) that's recommended over installating everything locally.

<details>
<summary>🎥 Installation - Rideshare on a Mac, Ruby, PostgreSQL, Gems</summary>
<div>
  <a href="https://www.loom.com/share/8bfc4e79758a42d39cead8f6637aa314">
    <img style="max-width:300px;" src="https://cdn.loom.com/sessions/thumbnails/8bfc4e79758a42d39cead8f6637aa314-1714771702452-with-play.gif">
  </a>
</div>
</details>

## Homebrew Packages
First, install [Homebrew](https://brew.sh).

### Graphviz
Optional, development only, for generating Entity Relationship Diagrams (ERD) automatically with migrations.
```sh
brew install graphviz
```

## Ruby Version Manager
Before installing Ruby, install a *Ruby version manager*. The recommended one is [Rbenv](https://github.com/rbenv/rbenv). Run:

```sh
brew install rbenv
```

## PostgreSQL
PostgreSQL 16 or greater is required. Installation may be via Homebrew, although the recommended method is [Postgres.app](https://postgresapp.com)

### PostgresApp
- Once installed, from the Menu Bar app, choose "Open Postgres" then click the "+" icon to create a new PostgreSQL 16 server


## Ruby
Run `cat .ruby-version` from the Rideshare directory to find the needed version of Ruby.

For example, if `3.2.2` is listed, run:

```sh
rbenv install 3.2.2
```

Run `rbenv versions` to confirm the correct version is active. The current version has an asterisk.

```sh
  system
* 3.2.2 (set by /Users/andy/Projects/rideshare/.ruby-version)
```

Running into rbenv trouble? Review *Learn how to load rbenv in your shell* using [`rbenv init`](https://github.com/rbenv/rbenv).

## Bundler and Gems
Bundler is included when you install Ruby using Rbenv. You're ready to install the Ruby gems for Rideshare.

Run the following command from the Rideshare directory:

```sh
bundle install
```

## Rideshare Development Database
⚠️  This scripts expects PostgreSQL version 16. If you see syntax errors with underscore numbers like `10_000`, it's probably from using an older version that doesn't support that number style.

⚠️   Normally in Ruby on Rails applications, you'd run `bin/rails db:create` to create the development and test databases. Don't do that here. Rideshare uses a custom Rake task.

`db:create` only creates a single database owned by whichever role is in `DATABASE_URL`. Rideshare needs more than that: several roles (`owner`, `app`, `app_readonly`, `readwrite_users`, `readonly_users`) with per-role connection limits and timeouts, a dropped `public` schema, a `rideshare` schema, and `ALTER DEFAULT PRIVILEGES` so future tables are granted correctly. None of that is expressible in `config/database.yml`.

The task is [`db:provision`](lib/tasks/db_provision.rake), and the SQL it runs lives in [`db/*.sql`](db). Don't run it yet.

<details>
<summary>🎥 Rideshare DB setup. Common issues during provisioning</summary>
<a href="https://www.loom.com/share/fc919520089c4e0abb2c0a02b68bbd91">
  <img style="max-width:300px;" src="https://cdn.loom.com/sessions/thumbnails/fc919520089c4e0abb2c0a02b68bbd91-with-play.gif">
</a>
</div>
</details>

Before you run it, let's set some environment variables. Open [`lib/tasks/db_provision.rake`](lib/tasks/db_provision.rake) and read the comments at the top for more info about these env vars:

- `RIDESHARE_DB_PASSWORD` — the password assigned to the roles it creates
- `DB_URL` — a superuser connection, used to bootstrap before the roles exist

Generate a password and set both values:

```sh
export RIDESHARE_DB_PASSWORD=$(openssl rand -hex 12)
export DB_URL='postgres://postgres:@localhost:5432/postgres'
```

⚠️  This generates a password using `openssl`, assuming it's installed and available.

Once you've set values, run `echo $RIDESHARE_DB_PASSWORD` (and `echo $DB_URL`) to make sure they're set.

Once both are set, you're ready to provision:

```sh
bin/rails db:provision
```

Each SQL file is reported as it runs, and the task stops with the file name and the PostgreSQL error if anything fails. If the roles or database already exist it refuses to run, rather than reporting a wall of errors — use `bin/rails db:provision:reset` to start over.

Next, add the password to the special `~/.pgpass` file. This lets us put the PostgreSQL user in the connection string without also supplying the password:

```sh
bin/rails db:provision:pgpass
```

That appends the entries it needs (skipping any already present) and sets the file mode to `0600`. Refer to `postgresql/.pgpass.sample` for the format. Each line looks like the one below, where the last segment is the password you generated:

```sh
localhost:5432:rideshare_development:owner:2C6uw3LprgUMwSLQ
```

### Provisioning tasks

| Task | Purpose |
| --- | --- |
| `bin/rails db:provision` | Roles, database, schema, grants and default privileges |
| `bin/rails db:provision:test` | The `rideshare_test` database and role (idempotent) |
| `bin/rails db:provision:pgpass` | Append connection passwords to `~/.pgpass` |
| `bin/rails db:provision:grants` | Re-apply grants and default privileges |
| `bin/rails db:provision:teardown` | Drop the databases and roles |
| `bin/rails db:provision:reset` | Teardown, provision, test database, then `db:migrate` |

All of them read `DB_URL`; the ones that assign passwords also read `RIDESHARE_DB_PASSWORD`.

> [!WARNING]
> `bin/rails db:schema:load` and `db:prepare` replay `db/structure.sql`, which drops and recreates the `rideshare` schema. PostgreSQL stores default privileges against the schema's OID, so recreating the schema silently discards every schema-level grant and `ALTER DEFAULT PRIVILEGES` rule — leaving `app` unable to see its own tables. Run `bin/rails db:provision:grants` afterwards to restore them. `db:migrate` does not have this problem.

Finally, run `export DATABASE_URL=<value from .env>`, getting the value from the `.env` file in this project, set as the value of the `DATABASE_URL` environment variable.

Confirm that's a non-empty value by running `echo $DATABASE_URL`.

Once `DATABASE_URL` is set, we'll use it as an argument to `psql` to connect to the database. Run `psql $DATABASE_URL` to do that.

Once connected, you're good to go. If you'd like to do more checks, expand the checks and run through them below.

<details open>

<summary>Installation Checks</summary>

From within psql, run this:

```sql
SELECT current_user;
```

Confirm user `owner` is displayed.

```sql
owner@localhost:5432 rideshare_development# select current_user;
 current_user
 --------------
  owner
```

From psql, run the *describe namespace* meta-command:

```sql
\dn
```

Verify the `rideshare` schema is displayed.

```sql
owner@localhost:5432 rideshare_development# \dn
  List of schemas
   Name    | Owner
-----------+-------
 rideshare | owner
```

Now that you've confirmed the `owner` user and the `rideshare` schema have been set up correctly, you can run the migrations to create Rideshare's tables.
</details>


## Run Migrations
Run migrations the standard way:

```sh
bin/rails db:migrate
```

Run the *describe table* meta command next: `\dt`. Rideshare tables like `users`, `trips` are listed.

Note that migrations are preceded by the command `SET role = owner`, so they're run with `owner` as the owner of database objects.

See `lib/tasks/migration_hooks.rake` for more details.

If migrations ran successfully, you're good to go!

## Data Loads
To load some sample data, check out: [db/README.md](db/README.md)


# Development Guides and Documentation

## Troubleshooting
The Rideshare repository has many `README.md` files within subdirectories. Run `find . -name 'README.md'` to see them all.

- For expanded installation and troubleshooting, visit: [Development Guides](https://github.com/andyatkinson/development_guides)
- For DB things: [db/README.md](db/README.md)
- For database scripts: [db/scripts/README.md](db/scripts/README.md)
- For PostgreSQL things: [postgresql/README.md](postgresql/README.md)
- For Docker things: [docker/README.md](docker/README.md)
- For DB scrubbing: [db/scrubbing/README.md](db/scrubbing/README.md)
- For test environment details in Rideshare, check out: [TESTING.md](TESTING.md)
- For Guides and Tasks in this repo, check out: [Guides](GUIDES.md)

# User Interfaces
Although Rideshare is an *API-only* app, there are some UI elements.

Rideshare runs [PgHero](https://github.com/ankane/pghero) which has a UI.

Connect to it:

```sh
bin/rails server
```

Once that's running, visit <http://localhost:3000/pghero> in your browser to see it.

![Screenshot of PgHero for Rideshare](https://i.imgur.com/VduvxSK.png)


## Docker Dev Env
> [!TIP]
> For 2026, this is the recommended dev env setup method.

Clone the repo then run the following steps:
```sh
# Terminal #1: Bring containers up (initially empty DB)
docker compose up

# Terminal #2: Create and populate DB
docker compose exec -it app bin/rails db:provision

# Run migrations
docker compose exec -it app bin/rails db:migrate

# Load data (takes around 5 minutes)
docker compose exec -it app bin/rails data_generators:generate_all

# Check out the data
docker compose exec -it app bin/rails dbconsole
```

Set up `pg_stat_statements` as a superuser for Rideshare:
```sh
# Connect as the postgres superuser to rideshare_development database
docker container exec -it rideshare-db-1 psql -U postgres -d rideshare_development

# Create PGSS inside the rideshare schema from psql:
CREATE EXTENSION IF NOT EXISTS pg_stat_statements SCHEMA rideshare;
```

Bring it down, optionally use "-v" to remove mapped volumes:
```sh
docker compose down
docker compose down -v
```

## Docker (Administrator)
Docker setup added in 2026 (`Dockerfile` and `docker-compose.yml` and `build.sh`)

```sh
# build container
sh build.sh

# Cleanup commands
docker images # look for images to prune
docker volume prune -f
docker system prune -a --volumes -f

# build for GitHub
docker build -t ghcr.io/andyatkinson/rideshare:latest .
echo YOUR_TOKEN | docker login ghcr.io -u YOUR_USERNAME --password-stdin # Check 1Password for token
docker push ghcr.io/andyatkinson/rideshare:latest

# Or the .github workflow
```

At this point, links should work!
- `http://localhost:3000`
- `http://localhost:3000/pghero`
