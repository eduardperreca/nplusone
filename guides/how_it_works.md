# How it works

You don't need this to use `nplusone`. It helps when a report surprises you, or when
one is missing.

## Counting

Ecto sends a telemetry event after each query, in the process that ran it. Inside a
scope, `nplusone` counts these events by repo, SQL text and call site.

Parameters are sent separately from the SQL (`$1`), so a loop produces the same text
each time. When the scope ends, a query is reported if it ran at least `:threshold`
times with more than one set of parameters. The same query with the *same*
parameters is a matter for a cache, not an N+1, and isn't reported.

## Other processes

A process started inside a scope, with `Task.async/1` or `Task.async_stream/3`, knows
who started it through the `$callers` key. Its queries count for that scope, as long
as the scope is still open.

`assign_async`, `start_async` and `Task.start/1` usually finish after the callback
has returned. Outside tests, wrap their function:

```elixir
assign_async(socket, :stats, fn ->
  Nplusone.scope(fn -> {:ok, %{stats: Stats.load(user)}} end, label: "stats")
end)
```

## Scopes inside scopes

A request, a LiveView callback or a job that starts inside another scope joins it.
`Nplusone.scope/2` and `Nplusone.assert_no_n_plus_one/2` are always scopes of their
own, and their queries don't count for the outer one.

## Limits

- Only `SELECT` and `WITH` queries are checked.
- LiveView sends no telemetry for `handle_info` and `terminate`. Use
  `Nplusone.scope/2` there.
- If a request raises before a response is sent, its scope is dropped.
- MySQL and SQLite write `in ^list` with one placeholder for each item, so lists of
  different lengths are different queries.
- When a function in a `Task` ends with the repo call, its line is no longer on the
  stack, and the call site is shown as unknown.
- A scope keeps at most 1,000 different queries, so memory is bounded.

## Why it doesn't report unused preloads

That would need to know when an association is read. In Elixir `post.comments` is a
map lookup, which no library can observe without replacing your data with something
else.
