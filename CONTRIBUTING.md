# Contributing

Bug reports, false positives and pull requests are welcome.

## Running the tests

The tests run against a real database. Postgres is the default:

```sh
docker run -d --name nplusone_pg -e POSTGRES_PASSWORD=postgres -p 5443:5432 postgres:17
mix deps.get
mix test
```

To run them on MySQL or SQLite, set `DB`:

```sh
docker run -d --name nplusone_mysql -e MYSQL_ROOT_PASSWORD=mysql -p 3307:3306 mysql:8.4
DB=mysql mix test
DB=sqlite mix test
```

`DATABASE_URL` and `MYSQL_URL` override the connection URLs.

## Before opening a pull request

```sh
mix format
mix compile --warnings-as-errors
mix credo --strict
mix dialyzer
mix test
```

CI runs the same checks on every push.

Keep pull requests small, add a test that fails without the change, and add
a line to `CHANGELOG.md` under an "Unreleased" heading.
