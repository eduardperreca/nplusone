# nplusone

[![CI](https://github.com/eduardperreca/nplusone/actions/workflows/ci.yml/badge.svg)](https://github.com/eduardperreca/nplusone/actions/workflows/ci.yml)
[![Hex.pm](https://img.shields.io/hexpm/v/nplusone.svg)](https://hex.pm/packages/nplusone)

Ecto never loads associations behind your back, but a `Repo` call inside
`Enum.map` still sends one query per row, and nothing tells you until the page
gets slow. nplusone watches your repo's telemetry and tells you, with the line
that did it:

```
[warning] N+1 query: ran 5 times with different params in GET /posts

    (nplusone 0.4.0) test/support/blog.ex:63: anonymous fn/1 in MyApp.Blog.list_posts_with_comments/0

    SELECT c0."id", c0."body", c0."post_id" FROM "comments" AS c0 WHERE (c0."post_id" = $1)

hint: comments is loaded one post_id at a time. Preload the association with Repo.preload/2, or preload: in the first query.
```

That is real output from this repo's test suite. It works for Phoenix
requests, LiveView callbacks, Oban jobs and tests, including queries made from
`Task`s they start, in dev and test, and in production with sampling.

## Install

With [Igniter](https://hex.pm/packages/igniter):

```sh
mix igniter.install nplusone
```

It shows a diff and then sets up everything below: `stacktrace: true` on your
repos and `config :nplusone, attach: [...]` in `config/dev.exs` and
`config/test.exs`, `plug Nplusone.Plug` before your router, and the
end-of-suite summary in `test/test_helper.exs`.

By hand:

```elixir
# mix.exs
{:nplusone, "~> 0.4"}

# lib/my_app_web/endpoint.ex, on the line before `plug MyAppWeb.Router`
plug Nplusone.Plug

# config/dev.exs and config/test.exs
config :nplusone, attach: [event_prefix: [:my_app, :repo]]
config :my_app, MyApp.Repo, stacktrace: true
```

`event_prefix` is your repo's telemetry prefix: `MyApp.Repo` emits
`[:my_app, :repo, :query]` unless you set `telemetry_prefix`. You can also call
`Nplusone.attach/1` from code with the same options. Without `attach` the Plug
does nothing, so it can stay in the endpoint in every environment.

`stacktrace: true` (Ecto 3.8+) is what gives the file and line. Without it you
still get the query and the count.

Put the plug right before the router, after `Plug.Parsers`. Phoenix closes the
scope even when the router raises, but not when a plug between
`Nplusone.Plug` and the router does.

Needs Elixir 1.17+ and OTP 26.2+. Tested on Postgres, MySQL and SQLite.

## Guides

- [Getting started](guides/getting_started.md)
- [Fixing an N+1](guides/fixing_n_plus_one.md)
- [Checking in tests](guides/testing.md)
- [Production and LiveDashboard](guides/production.md)
- [How it works](guides/how_it_works.md)

## Usage

### Tests

```elixir
test "post index has no N+1", %{conn: conn} do
  Nplusone.assert_no_n_plus_one(fn -> get(conn, ~p"/posts") end)
end
```

It raises `Nplusone.Error` with the same message as above and returns what the
function returns. LiveViews and Oban jobs work the same way:

```elixir
{:ok, view, _html} = Nplusone.assert_no_n_plus_one(fn -> live(conn, ~p"/posts") end)
Nplusone.assert_no_n_plus_one(fn -> render_click(view, "load_more") end)
Nplusone.assert_no_n_plus_one(fn -> perform_job(MyApp.Worker, %{id: 1}) end)
```

The first line checks both the disconnected render and the connected mount,
which runs in the LiveView's own process. `assign_async` and `start_async`
work run in their own processes too; they are counted when the test waits for
them inside the function, for example with `render_async(view)`. To fail every request in the test
suite instead, attach with `mode: :raise` in `test_helper.exs`.

### The whole suite at once

`Nplusone.ExUnit.start()` in `test/test_helper.exs` (the installer adds it)
prints every N+1 seen during `mix test` when the suite ends, grouped by call
site. With the default `:log` mode nothing fails, so you can add nplusone to
an existing suite and get the full list in one run:

```
nplusone: 2 N+1 queries in 3 tests

  (nplusone 0.4.0) test/support/blog.ex:63: anonymous fn/1 in MyApp.Blog.list_posts_with_comments/0
    SELECT c0."id", c0."body", c0."post_id" FROM "comments" AS c0 WHERE (c0."post_id" = $1)
    found 3 times, up to 4 queries each, in:
      MyAppWeb.PostLiveTest test lists posts
      MyAppWeb.PostLiveTest test reloads posts
    hint: comments is loaded one post_id at a time. Preload the association with Repo.preload/2, or preload: in the first query.

  (nplusone 0.4.0) test/support/blog.ex:87: anonymous fn/1 in MyApp.Blog.list_comments_with_posts/0
    SELECT p0."id", p0."title" FROM "posts" AS p0 WHERE (p0."id" = $1)
    found 1 time, up to 4 queries each, in:
      MyAppWeb.PostLiveTest test lists comments with their posts
    hint: posts is fetched one id at a time. Preload the association, or load all rows in one query with where: x.id in ^ids.
```

On Elixir 1.17 and 1.18, an N+1 seen in a `setup` block has no test name.

To also write the summary to a file, for example to upload it from CI, use
`Nplusone.ExUnit.start(path: "tmp/nplusone.txt")`.

To catch new N+1s without fixing the old ones first, give it a baseline file:

```elixir
Nplusone.ExUnit.start(baseline: "test/nplusone_baseline.exs")
```

Write it with a full run, `NPLUSONE_BASELINE=write mix test`, and commit it.
From then on the suite fails on an N+1 that isn't in the file. Entries are
the enclosing function and the SQL, not the line number, so editing code
above a query keeps them valid. A full run also lists the entries it no longer
sees; write the file again the same way to drop them. It is not written when
tests fail.

### Your own scopes

Anything that is not a request, a LiveView callback or an Oban job can be
checked with `scope/2`:

```elixir
Nplusone.scope(fn -> MyApp.Reports.monthly(account) end, label: "monthly report")
```

That includes LiveView async work outside tests:

```elixir
assign_async(socket, :stats, fn ->
  Nplusone.scope(fn -> {:ok, %{stats: Stats.load(user)}} end, label: "stats")
end)
```

### Production

```elixir
Nplusone.attach(
  event_prefix: [:my_app, :repo],
  sample_rate: 0.01,
  mode: fn detection -> Sentry.capture_message(Nplusone.Detection.format(detection)) end
)
```

`mode` can be `:log` (default), `:raise`, or a function that receives each
`Nplusone.Detection`. Only sampled scopes are tracked. Note that
`stacktrace: true` makes Ecto capture a stacktrace on every query, sampled or
not; leave it off in production if that cost matters to you.

### LiveDashboard

With [phoenix_live_dashboard](https://hex.pm/packages/phoenix_live_dashboard),
nplusone can keep the last 100 detections in memory and show them on a
dashboard page, with the scope, call site, SQL, count, hint and time, and a
button to clear them:

```elixir
# lib/my_app_web/router.ex
live_dashboard "/dashboard", additional_pages: [nplusone: Nplusone.DashboardPage]

# config/dev.exs
config :nplusone, attach: [event_prefix: [:my_app, :repo], dashboard: true]
```

Without `dashboard: true` nothing is kept. The page doesn't replace `:mode`:
detections are still logged, raised or passed to your function. Each node
keeps its own; the page shows the node selected in the dashboard.

### Options

| Option | Default | |
| --- | --- | --- |
| `:event_prefix` | required | repo telemetry prefix, or a list of them |
| `:threshold` | `3` | runs of one query in one scope that count as N+1 |
| `:mode` | `:log` | `:log`, `:raise` or a 1-arity function |
| `:sample_rate` | `1.0` | fraction of scopes to check |
| `:allow` | `[]` | see below |
| `:scopes` | `[:live_view, :oban]` | telemetry scopes to enable |
| `:dashboard` | `false` | keep detections for `Nplusone.DashboardPage` |

All but `:event_prefix`, `:scopes` and `:dashboard` can also be passed to
`Nplusone.Plug`, `scope/2` and `assert_no_n_plus_one/2`.

`:allow` takes strings and regexes, matched against the SQL,
`{:source, "table"}`, matched against the table queried, and modules,
`{module, function}` or `{module, function, arity}`, matched against the call
site (anonymous functions match the function they are defined in):

```elixir
allow: [{:source, "settings"}, ~r/pg_\w+/, {MyApp.Cache, :warm}]
```

## How it works

Each query's telemetry event runs in the process that made the query. Inside
a scope, nplusone keeps a count in the process dictionary keyed by repo, SQL
text and call site. A process started inside a scope (`Task.async`,
`Task.async_stream`, Ecto's parallel preloads, a LiveView under test) has the
scope's process in `$callers`; its queries are counted in an ETS table and
added to the scope when it ends. Ecto sends parameters separately (`$1`), so a loop
produces the same SQL text every time. When the scope ends, a query is
reported if it ran at least `threshold` times and with more than one set of
parameters. The last rule comes from Ruby's Prosopite: the same query with the
same params over and over is a caching question, not an N+1.

The cost per query, measured on an M-series laptop: about 0.05 µs outside a
scope and 0.5 µs inside one.

Scopes:

- `Nplusone.Plug`: from the plug to just before the response is sent.
- LiveView: `mount`, `handle_params`, `handle_event`, `render`, and
  LiveComponent `update` and `handle_event`, through Phoenix's telemetry
  events.
- Oban: each job, through `[:oban, :job, ...]` events.
- `Nplusone.scope/2` and `Nplusone.assert_no_n_plus_one/2`.

A Plug, LiveView or Oban scope opened inside another scope is merged into
the outer one. `scope/2` and `assert_no_n_plus_one/2` always run as their own
scope.

## Limits

- Queries from a spawned process count only while the scope that started it
  is open. `Task.async` plus `Task.await`, `Task.async_stream` and parallel
  preloads are covered. `assign_async`, `start_async` and `Task.start` usually
  finish after the callback has returned, and LiveView sends no telemetry for
  them, so outside tests wrap their function in `scope/2`.
- If a function run in a `Task` ends with the repo call, its own frame is gone
  from the stacktrace (a tail call), and the call site shows as unknown.
- LiveView `handle_info` and `terminate` have no telemetry events, so they are
  not scopes. Wrap the code in `scope/2` if you need them checked.
- `:raise` mode only raises in the Plug, `scope/2` and
  `assert_no_n_plus_one/2`. LiveView and Oban scopes are closed from a
  telemetry handler, where an exception would detach the handler without
  reaching your code, so they log instead.
- Only `SELECT` and `WITH` queries are checked.
- Values written into the query (`where: p.id == 1`, not `^id`) become part
  of the SQL text, so each one counts as a different query. A scope keeps at
  most 1,000 distinct queries, and spawned processes at most 100,000 rows in
  total, so this can't use unbounded memory.
- If a request raises before a response is sent, its scope is dropped.
- MySQL and SQLite render `in ^list` with one placeholder per item, so lists
  of different lengths are different queries there. Postgres uses
  `= ANY($1)`.
- No fix suggestions beyond the one-line hint.

## Why not unused preload detection

Ruby's Bullet also reports preloads that are never used. That needs to know
when an association is read, and in Elixir it can't be known: `post.comments`
is a plain map lookup that no library can observe. The only way would be to
put a wrapper struct in place of the preloaded list, and that breaks normal
code: pattern matching on `[first | _]`, `length/1`, `is_list/1`, JSON
encoding. A detector that changes your data is worse than none, so nplusone
doesn't do it.

## Compared to other libraries

- [one_plus_n_detector](https://github.com/san650/one_plus_n_detector)
  (0.1.1, 2018) hooks into Ecto's `loggers` option, which Ecto 3 removed. It
  compares each query to the previous one in a single global GenServer, so
  queries from all processes go through one process and are mixed together,
  and it prints a count without the query or where it ran.
- [ecto_n_plus_one](https://github.com/srcrip/ecto_n_plus_one) (0.1.0, 2026)
  also uses telemetry, the process dictionary and a distinct-params check.
  At runtime it groups queries per process by time (a 2 second idle window)
  instead of by request, LiveView callback or job, and you supply the
  reporting function and your app's module namespaces. Its test helper counts
  queries from processes started by the test; nplusone does that in every
  scope, not only in tests. nplusone adds the Plug, LiveView and Oban scopes,
  log and raise modes, sampling and the hint.

## See also

Other Ecto libraries from the same author:

- [ecto_automigrate](https://github.com/eduardperreca/ecto_automigrate): generate Ecto migrations from changes to your schemas
- [ecto_partition](https://github.com/eduardperreca/ecto_partition): create and drop time-range Postgres partitions from your app
- [ecto_api_keys](https://github.com/eduardperreca/ecto_api_keys): prefixed, hashed API keys with scopes, rotation and a Plug

## License

MIT
