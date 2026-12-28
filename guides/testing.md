# Checking in tests

A test is the best place to stop an N+1 from coming back. You can check one
function, or the whole suite.

## One function

`Nplusone.assert_no_n_plus_one/2` returns what the function returns, and raises
`Nplusone.Error` if it ran an N+1:

```elixir
test "the index has no N+1", %{conn: conn} do
  for _ <- 1..3, do: post_fixture_with_comments()

  conn = Nplusone.assert_no_n_plus_one(fn -> get(conn, ~p"/posts") end)

  assert html_response(conn, 200)
end
```

**Insert at least 3 rows.** With fewer, the query doesn't repeat enough to be
reported, and the test passes whatever the code does.

It works the same for LiveView and Oban:

```elixir
{:ok, view, _html} = Nplusone.assert_no_n_plus_one(fn -> live(conn, ~p"/posts") end)
Nplusone.assert_no_n_plus_one(fn -> render_click(view, "load_more") end)
Nplusone.assert_no_n_plus_one(fn -> perform_job(MyApp.Worker, %{id: 1}) end)
```

Work started with `assign_async` counts if the test waits for it inside the
function, with `render_async(view)`.

## The whole suite

To see every N+1 your tests run into, without failing any of them:

```elixir
# test/test_helper.exs
Nplusone.ExUnit.start()
ExUnit.start()
```

A summary is printed when the suite ends, grouped by the line that ran the query.

To also write it to a file, for example to upload it from CI:

```elixir
Nplusone.ExUnit.start(path: "tmp/nplusone.txt")
```

## Stop new ones, fix the old ones later

A suite that has been around for a while may have dozens. Record them in a file, so
that only new ones fail:

```elixir
Nplusone.ExUnit.start(baseline: "test/nplusone_baseline.exs")
```

```sh
NPLUSONE_BASELINE=write mix test
```

Commit the file. From now on the suite fails on an N+1 that isn't in it. After you
fix some, a full run lists the entries it no longer sees: write the file again the same
way to drop them.

Entries hold the function and the SQL, not the line, so moving code around doesn't
make them wrong. The file isn't written if a test fails, because that test may have
stopped before its queries.

## Fail on every N+1

When none are left, make them errors:

```elixir
# test/test_helper.exs
Nplusone.attach(event_prefix: [:my_app, :repo], mode: :raise)
```

This raises for requests, `Nplusone.scope/2` and
`Nplusone.assert_no_n_plus_one/2`. LiveView callbacks and Oban jobs can't raise from
where they are checked, so they are logged. The baseline file covers those too.
