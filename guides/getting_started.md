# Getting started

This guide turns `nplusone` on in a Phoenix app and explains its report.

## Install

With [Igniter](https://hex.pm/packages/igniter), one command changes the files
below, after showing you the diff:

```sh
mix igniter.install nplusone
```

By hand:

```elixir
# mix.exs
{:nplusone, "~> 0.5"}
```

```elixir
# config/dev.exs and config/test.exs
config :nplusone, attach: [event_prefix: [:my_app, :repo]]
config :my_app, MyApp.Repo, stacktrace: true
```

```elixir
# lib/my_app_web/endpoint.ex, on the line before `plug MyAppWeb.Router`
plug Nplusone.Plug
```

`event_prefix` is the telemetry prefix of your repo: `MyApp.Repo` uses
`[:my_app, :repo]`, unless you set `:telemetry_prefix`. `stacktrace: true` is what
lets the report name the file and line.

The plug does nothing where `nplusone` isn't attached, so it can stay in the
endpoint in production.

## Read the report

Open a page of your app. If it has an N+1, the log shows:

```
[warning] N+1 query: ran 5 times with different params in GET /posts

    (my_app 0.1.0) lib/my_app/blog.ex:63: anonymous fn/1 in MyApp.Blog.list_posts_with_comments/0

    SELECT c0."id", c0."body", c0."post_id" FROM "comments" AS c0 WHERE (c0."post_id" = $1)

hint: comments is loaded one post_id at a time. Preload the association with Repo.preload/2, or preload: in the first query.
```

From the top: how many times the query ran and in which request, the line that
ran it, the SQL, and a hint. [Fixing an N+1](fixing_n_plus_one.md) shows what to
write instead.

## What is checked

| Where | How |
| --- | --- |
| Requests | `Nplusone.Plug` |
| LiveView callbacks and components | Automatic |
| Oban jobs | Automatic |
| Anything else | `Nplusone.scope/2` |

```elixir
Nplusone.scope(fn -> MyApp.Reports.monthly(account) end, label: "monthly report")
```

## Nothing shows up?

- The same query has to run at least 3 times in one scope, with different
  parameters. With only two rows in your database there is nothing to see. Add
  rows, or lower `:threshold`.
- Check that `:event_prefix` matches your repo.
- Queries outside a scope are ignored, such as those from `iex`.
- A value written into the query, `where: p.id == 1`, makes a different SQL text
  each time. Use `^id`.

## Next

- [Checking in tests](testing.md)
- [Production and LiveDashboard](production.md)
