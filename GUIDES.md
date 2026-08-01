# Guides

## Set Up Databases
Requires `DB_URL` (a superuser connection) and `RIDESHARE_DB_PASSWORD`.

```sh
bin/rails db:provision

bin/rails db:provision:test
```

## Set Database Connection
Use the readwrite `owner` role for schema modifications.

This is not a superuser role, although it does have write capabilities.

The password is supplied from `~/.pgpass`.

```sh
export DATABASE_URL="postgres://app:@localhost:5432/rideshare_development"
```

The `app` user cannot `TRUNCATE` tables.

## Teardown Databases
This is mostly useful for testing the "setup" automation. You wouldn't want to do this normally because you'd lose your data.

```sh
bin/rails db:provision:teardown
```

## Generate Data
```sh
bin/rails db:reset

bin/rails data_generators:generate_all
```

## Simulate App Activity
Start up the server in one terminal:

```sh
bin/rails server
```

In another terminal, run the script:
```sh
bin/rails simulate:app_activity
```

Or run it with a iteration count, for example 2 or more:
```sh
bin/rails simulate:app_activity[2]
```

## Local Circle CI
Inspired by [Issue #99](https://github.com/andyatkinson/rideshare/issues/99) from @momer.

Using this configuration, Circle CI can use its configuration and run locally.

Currently there is this error: "invalid UTS mode"

```sh
brew install circleci

circleci local execute -c process.yml build # works

circleci local execute -c process.yml test # error
```

## Scrub Database
```sh
cd db

sh scrubbing/scrubber.sh
```

## PgBouncer Prepared Statements
* Configure `pool_mode` to be `statement` in the PgBouncer config file
* Disable Query Logs (unfortunately) (`config/application.rb`)
* Make sure Prepared Statements aren't disabled in `config/database.yml`
* Connect through port 6432 and confirm prepared statements work correctly
