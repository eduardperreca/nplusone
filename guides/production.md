# Production and LiveDashboard

Development data is small, and some N+1 only appear with real data. You can check a
fraction of production traffic, and look at the results in a dashboard.

## Sample some requests

```elixir
# lib/my_app/application.ex, before Supervisor.start_link/2
Nplusone.attach(
  event_prefix: [:my_app, :repo],
  sample_rate: 0.01,
  mode: &MyApp.QueryAlerts.report/1
)
```

`sample_rate: 0.01` checks one scope in a hundred. A `:mode` function has to be set
from code: the configuration of a release can't hold one.

## Send them somewhere

The function gets a `t:Nplusone.Detection.t/0`:

```elixir
defmodule MyApp.QueryAlerts do
  def report(%Nplusone.Detection{} = detection) do
    Sentry.capture_message(Nplusone.Detection.format(detection),
      extra: %{count: detection.count, scope: detection.scope}
    )
  end
end
```

It runs in the process that made the queries, just before the response is sent, so
keep it short.

## What it costs

Counting a query takes about 0.5 µs inside a checked scope and 0.05 µs outside,
measured on an M-series laptop. `stacktrace: true` on the repo costs more, because
Ecto then captures a stacktrace for every query, sampled or not. Without it you
still get the SQL, the count and the scope, but not the line.

## See them in LiveDashboard

```elixir
# lib/my_app_web/router.ex
live_dashboard "/dashboard", additional_pages: [nplusone: Nplusone.DashboardPage]
```

```elixir
# config/dev.exs
config :nplusone, attach: [event_prefix: [:my_app, :repo], dashboard: true]
```

The page lists the last 100 detections, with a button to clear them. They are kept
in memory, separately on each node: choose the node at the top of the dashboard.

The SQL of your app is on that page. In production, put the dashboard behind
authentication, as its own documentation recommends.
