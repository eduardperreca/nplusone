# Changelog

## v0.5.0 (2026-12-28)

### Added

- `:allow` takes `{:source, "settings"}`, to never report queries on a table, whatever quotes the adapter puts around its name (#4).
- `Nplusone.ExUnit.start(path: path)` also writes the end-of-suite summary to a file, for example to upload it from CI (#3).
- With `baseline: path`, a full run of the suite lists the entries in the file it no longer sees, so the file can shrink (#6).
- The end-of-suite summary lists test names on Elixir 1.17 and 1.18 too, except for N+1s seen in a `setup` block (#5).

## v0.4.1 (2026-12-27)

- Guides for the common tasks, and a main page with the public API.

## v0.4.0 (2026-12-27)

### Fixed

- With `Nplusone.ExUnit.start()` on OTP older than 26.2, recording a detection raised, failing the request or test that ran the query. The test name is now left out there.

### Added

- `Nplusone.ExUnit.start(baseline: path)`: `NPLUSONE_BASELINE=write mix test` writes the N+1s the suite sees to `path` (not when tests fail); later runs fail the suite on an N+1 that isn't in the file. Entries are the enclosing function and the SQL, so they survive edits above the query (#6).
- `Nplusone.DashboardPage`, a Phoenix LiveDashboard page with the last 100 detections: scope, call site, SQL, count, hint and time, and a button to clear them. Turned on with `dashboard: true` in `attach/1`; without it nothing is stored. `phoenix_live_dashboard` is an optional dependency (#7).

## v0.3.0 (2026-12-26)

### Added

- `Nplusone.ExUnit.start/0`: prints every N+1 seen during `mix test`, grouped by call site, with counts, the tests that hit it (Elixir 1.19+) and the hint.
- `mix igniter.install nplusone` sets up the repo config, the attach config, the plug and the test summary. `igniter` is an optional dependency.
- `config :nplusone, attach: [...]`: attach from config when the app starts, without code.
- The test suite runs on MySQL and SQLite as well as Postgres.
- `Nplusone.Detection.hint/1` is public.
- CONTRIBUTING.md and issue templates.

### Fixed

- The table-specific hints only recognised Postgres SQL. They now also match MySQL (`` `col` = ? ``) and SQLite (`"col" = ?`).

### Notes

- `assign_async` and `start_async` work is counted inside an explicit scope (tested with a real LiveView). Outside tests LiveView sends no telemetry for it, so wrap it in `scope/2`.
- Unused preload detection was considered and left out: it can't be done without changing the preloaded data. See the README.


## v0.2.0 (2026-12-26)

### Added

- Queries from processes started inside a scope (`Task.async`, `Task.async_stream`, parallel preloads, a LiveView under test) count toward that scope, found through `$callers`. `assert_no_n_plus_one/2` around `live/2` now also checks the connected mount.
- LiveView `render` is a scope.
- Options are validated: unknown keys and bad values raise `ArgumentError`.
- `Nplusone.Detection` `:call_site` can be `:unknown` when the stacktrace has no frame from your code.

### Fixed

- `:rand` was called on every scope, which changed the results of code that seeds `:rand` in the same process. It is now only called when `sample_rate` is below 1.0.
- A `:mode` callback that raised failed the request, and inside a LiveView or Oban scope made telemetry detach the handler, which turned those scopes off until the next `attach/1`. The error is now logged.
- `attach/1` with a bad option detached the existing handlers before failing.
- `scope/2` lost an enclosing scope when it failed to start.
- A long scope running queries with values written into the SQL could grow without bound. A scope now keeps at most 1,000 distinct queries.
- The hint printed an empty table name for queries without a source.

### Changed

- The module-to-app lookup that finds the call site is cached. It cost about 16 µs per stack frame.
- Requires Elixir 1.17 and OTP 26.2.


## v0.1.0 (2026-12-26)

First release.

- Detect N+1 queries from the repo's `[..., :query]` telemetry event: the same SELECT run `threshold` times (default 3) in one scope with more than one set of params.
- Scopes: `Nplusone.Plug`, LiveView callbacks, Oban jobs, `Nplusone.scope/2`.
- Report the call site in your code (needs `stacktrace: true` on the repo), the SQL, the count and a hint.
- Modes: `:log`, `:raise`, or a function. `sample_rate` for production.
- `Nplusone.assert_no_n_plus_one/2` for tests.
- `:allow` list by SQL substring, regex or call site.
