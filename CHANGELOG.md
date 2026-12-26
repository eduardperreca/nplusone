# Changelog

## v0.1.0 (2026-12-26)

First release.

- Detect N+1 queries from the repo's `[..., :query]` telemetry event: the same SELECT run `threshold` times (default 3) in one scope with more than one set of params.
- Scopes: `Nplusone.Plug`, LiveView callbacks, Oban jobs, `Nplusone.scope/2`.
- Report the call site in your code (needs `stacktrace: true` on the repo), the SQL, the count and a hint.
- Modes: `:log`, `:raise`, or a function. `sample_rate` for production.
- `Nplusone.assert_no_n_plus_one/2` for tests.
- `:allow` list by SQL substring, regex or call site.
