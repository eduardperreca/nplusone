defmodule NplusoneTest do
  use ExUnit.Case

  import ExUnit.CaptureIO
  import ExUnit.CaptureLog
  alias Ecto.Adapters.SQL.Sandbox
  alias MyApp.{Blog, Comment, Post, Repo}

  setup do
    :ok = Sandbox.checkout(Repo)

    for i <- 1..3 do
      post = Repo.insert!(%Post{title: "post #{i}"})
      Repo.insert!(%Comment{body: "comment #{i}", post_id: post.id})
    end

    :ok
  end

  defp detect(fun, opts \\ []) do
    test = self()
    Nplusone.scope(fun, Keyword.put(opts, :mode, &send(test, {:detection, &1})))
    receive_all()
  end

  defp receive_all do
    receive do
      {:detection, d} -> [d | receive_all()]
    after
      0 -> []
    end
  end

  test "detects a query per association in a loop" do
    assert [d] = detect(&Blog.list_posts_with_comments/0)
    assert d.count == 3
    assert d.source == "comments"
    assert d.query =~ ~r/WHERE \(c0.["`]post_id["`] = (\$1|\?)\)/
    assert {MyApp.Blog, _fun, _arity, location} = d.call_site
    assert to_string(location[:file]) =~ "test/support/blog.ex"
  end

  test "does not flag a preload" do
    assert detect(&Blog.list_posts_preloaded/0) == []
  end

  test "does not flag below the threshold" do
    assert detect(&Blog.list_posts_with_comments/0, threshold: 4) == []
  end

  test "does not flag the same query with the same params" do
    assert detect(fn -> Blog.first_post_titles(5) end) == []
  end

  test "raise mode and assert_no_n_plus_one" do
    error =
      assert_raise Nplusone.Error, fn ->
        Nplusone.assert_no_n_plus_one(&Blog.list_comments_with_posts/0)
      end

    message = Exception.message(error)
    assert message =~ "N+1 query: ran 3 times with different params"
    assert message =~ "test/support/blog.ex:"
    assert message =~ "posts is fetched one id at a time"

    assert [_, _, _] = Nplusone.assert_no_n_plus_one(&Blog.list_posts_preloaded/0)
  end

  test "allowlist by call site and by query" do
    assert detect(&Blog.list_posts_with_comments/0,
             allow: [{MyApp.Blog, :list_posts_with_comments}]
           ) == []

    assert detect(&Blog.list_posts_with_comments/0, allow: [~r/FROM ["`]comments["`]/]) == []
    assert [_] = detect(&Blog.list_posts_with_comments/0, allow: [{MyApp.Blog, :other}])
  end

  test "allowlist by table" do
    assert detect(&Blog.list_posts_with_comments/0, allow: [{:source, "comments"}]) == []
    # The whole name has to match.
    assert [_] = detect(&Blog.list_posts_with_comments/0, allow: [{:source, "comment"}])
  end

  test "log mode and the plug scope" do
    log =
      capture_log(fn ->
        conn = Nplusone.Plug.call(Plug.Test.conn(:get, "/posts"), Nplusone.Plug.init([]))
        Blog.list_posts_with_comments()
        Plug.Conn.send_resp(conn, 200, "ok")
      end)

    assert log =~ "N+1 query: ran 3 times with different params in GET /posts"
    assert log =~ "comments is loaded one post_id at a time"
  end

  test "scope/2 inside a leftover plug scope still reports" do
    # A request that raised before sending leaves its scope open.
    Nplusone.Plug.call(Plug.Test.conn(:get, "/boom"), [])
    assert [_] = detect(&Blog.list_posts_with_comments/0)
  end

  test "queries outside a scope are ignored" do
    assert capture_log(&Blog.list_posts_with_comments/0) == ""
  end

  test "an Oban job is a scope" do
    log =
      capture_log(fn ->
        :telemetry.span([:oban, :job], %{job: %{worker: "MyApp.Worker"}}, fn ->
          {Blog.list_posts_with_comments(), %{}}
        end)
      end)

    assert log =~ "in Oban job MyApp.Worker"
  end

  test "the end-of-suite summary lists the call site and the test" do
    detect(&Blog.list_comments_with_posts/0)
    summary = Nplusone.ExUnit.summary()
    assert summary =~ ~r/nplusone: \d+ N\+1 quer/
    assert summary =~ "in MyApp.Blog.list_comments_with_posts/0"
    assert summary =~ ~r/FROM ["`]posts["`] AS p0 WHERE \(p0.["`]id["`] = (\$1|\?)\)/

    assert summary =~
             ~s|NplusoneTest test the end-of-suite summary lists the call site and the test|
  end

  test "a test with 'quotes', \\ and è is recorded from deep in a task", %{test: name} do
    task = fn -> Task.await(Task.async(fn -> detect(&Blog.list_posts_with_comments/0) end)) end
    # More frames than a stacktrace keeps.
    deep = Enum.reduce(1..50, task, fn _, inner -> fn -> [inner.()] end end)
    assert [_] = List.flatten(deep.())

    # The summary lists 5 tests per query, so look at what it is made from.
    tests = Enum.map(:ets.tab2list(Nplusone.Seen), &elem(&1, 2))
    assert {__MODULE__, name} in tests
  end

  @tag :tmp_dir
  test "the end-of-suite summary is also written to :path", %{tmp_dir: dir} do
    path = Path.join(dir, "new/nplusone.txt")
    detect(&Blog.list_comments_with_posts/0)

    printed = capture_io(fn -> Nplusone.ExUnit.after_suite(%{failures: 0}, path: path) end)
    assert printed =~ "in MyApp.Blog.list_comments_with_posts/0"
    assert File.read!(path) == printed
  end

  @tag :tmp_dir
  test "a baseline file is written on request, then only new N+1s are reported", %{
    tmp_dir: dir
  } do
    path = Path.join(dir, "baseline.exs")
    detect(&Blog.list_comments_with_posts/0)

    assert Nplusone.ExUnit.baseline(path, false) == :missing
    assert Nplusone.ExUnit.baseline(path, false, true) == :not_written
    refute File.exists?(path)

    assert {:written, seen} = Nplusone.ExUnit.baseline(path, true)
    entry = Enum.find(seen, &match?({"MyApp.Blog.list_comments_with_posts/0", _}, &1))
    assert entry
    assert {:checked, [], []} = Nplusone.ExUnit.baseline(path, false)

    gone = {"MyApp.Gone.fixed/0", "SELECT 1"}
    File.write!(path, inspect([gone | seen -- [entry]]))
    assert {:checked, [^entry], [^gone]} = Nplusone.ExUnit.baseline(path, false)
  end

  @tag :tmp_dir
  test "baseline entries no longer seen are listed, unless tests failed", %{tmp_dir: dir} do
    path = Path.join(dir, "baseline.exs")
    {:written, seen} = Nplusone.ExUnit.baseline(path, true)
    File.write!(path, inspect([{"MyApp.Gone.fixed/0", "SELECT 1"} | seen]))

    argv = System.argv()
    System.argv(["test"])
    on_exit(fn -> System.argv(argv) end)
    print = &capture_io(fn -> Nplusone.ExUnit.after_suite(%{failures: &1}, baseline: path) end)

    assert print.(0) =~ ~r/1 entry in .* no longer seen.*\n  MyApp.Gone.fixed\/0\n    SELECT 1/
    refute print.(1) =~ "no longer seen"
  end

  test "a run of some tests is not a full run" do
    assert Nplusone.ExUnit.full_run?(["test", "--seed", "0", "--cover"])

    for arg <- ~w(test/a_test.exs test/web apps/a/test/a_test.exs:3 --only --stale --failed) do
      refute Nplusone.ExUnit.full_run?(["test", arg])
    end
  end

  test "attaches from config when the app starts" do
    Nplusone.detach()
    Application.put_env(:nplusone, :attach, event_prefix: [:my_app, :repo], threshold: 4)

    try do
      Nplusone.Application.attach_from_config()
      assert detect(&Blog.list_posts_with_comments/0) == []
      Repo.insert!(%Post{title: "post 4"}) |> then(&Repo.insert!(%Comment{post_id: &1.id}))
      assert [_] = detect(&Blog.list_posts_with_comments/0)
    after
      Application.delete_env(:nplusone, :attach)
      Nplusone.attach(event_prefix: [:my_app, :repo])
    end
  end

  describe "bugs" do
    test "sample_rate 1.0 does not advance the caller's :rand state" do
      :rand.seed(:exsss, 42)
      expected = :rand.uniform(1_000_000)
      :rand.seed(:exsss, 42)
      Nplusone.scope(fn -> :ok end)
      assert :rand.uniform(1_000_000) == expected
    end

    test "a failing :mode callback is logged, not raised, and handlers stay attached" do
      log =
        capture_log(fn ->
          assert Nplusone.scope(&Blog.list_posts_with_comments/0, mode: fn _ -> raise "boom" end)
        end)

      assert log =~ "boom"

      Nplusone.attach(event_prefix: [:my_app, :repo], mode: fn _ -> raise "boom" end)

      try do
        capture_log(fn ->
          :telemetry.span([:oban, :job], %{job: %{worker: "W"}}, fn ->
            {Blog.list_posts_with_comments(), %{}}
          end)
        end)

        ids = Enum.map(:telemetry.list_handlers([:oban, :job]), & &1.id)
        assert {Nplusone, :span} in ids
      after
        Nplusone.attach(event_prefix: [:my_app, :repo])
      end
    end

    test "hints understand MySQL and SQLite placeholders" do
      mysql = %Nplusone.Detection{
        source: "comments",
        query: "SELECT c0.`id` FROM `comments` AS c0 WHERE (c0.`post_id` = ?)"
      }

      sqlite = %Nplusone.Detection{
        source: "posts",
        query: ~s|SELECT p0."id" FROM "posts" AS p0 WHERE (p0."id" = ?)|
      }

      assert Nplusone.Detection.hint(mysql) =~ "one post_id at a time"
      assert Nplusone.Detection.hint(sqlite) =~ "one id at a time"
    end

    test "the hint does not print an empty table name" do
      d = %Nplusone.Detection{query: ~s|SELECT 1 FROM x WHERE (x."id" = $1)|, count: 3}
      assert Nplusone.Detection.format(d) =~ "hint: the query runs once per item"
    end

    test "a scope keeps a bounded number of distinct queries" do
      Nplusone.scope(fn ->
        for i <- 1..1100, do: Repo.query!("SELECT #{i}")
        assert map_size(Process.get({Nplusone, :scope}).groups) == 1000
      end)
    end

    test "scope/2 that fails to start keeps the outer scope" do
      Nplusone.Plug.call(Plug.Test.conn(:get, "/"), [])
      outer = Process.get({Nplusone, :scope})
      Nplusone.detach()

      try do
        assert_raise ArgumentError, fn -> Nplusone.scope(fn -> :ok end) end
        assert Process.get({Nplusone, :scope}) == outer
      after
        Nplusone.attach(event_prefix: [:my_app, :repo])
      end
    end

    test "the dashboard keeps the last 100 detections, newest first" do
      on_exit(&Nplusone.Store.clear_recent/0)

      for n <- 1..150,
          do: Nplusone.Store.remember([%Nplusone.Detection{query: "SELECT #{n}", count: 3}])

      recent = Nplusone.Store.recent()
      assert length(recent) == 100
      assert [{%{query: "SELECT 150"}, _} | _] = recent
      assert {%{query: "SELECT 51"}, _} = List.last(recent)
    end

    test "unknown options and bad values raise" do
      assert_raise ArgumentError, fn -> Nplusone.scope(fn -> :ok end, treshold: 5) end
      assert_raise ArgumentError, fn -> Nplusone.scope(fn -> :ok end, mode: :raises) end
      assert_raise ArgumentError, fn -> Nplusone.attach(event_prefix: [:a], scopes: [:ecto]) end
      assert_raise ArgumentError, fn -> Nplusone.attach(event_prefix: [:a], dashboard: :yes) end
    end
  end

  describe "spawned processes" do
    test "queries in tasks count toward the scope that spawned them" do
      assert [d] = detect(&Blog.list_posts_with_comments_async/0)
      assert d.count == 3
      assert {MyApp.Blog, _fun, _arity, _location} = d.call_site
      assert :ets.info(Nplusone.Calls, :size) == 0
    end

    test "a tail call from a task has an unknown call site" do
      assert [d] = detect(&Blog.list_posts_with_comments_async_tail_call/0)
      assert d.call_site == :unknown
      assert Nplusone.Detection.format(d) =~ "tail call"
    end

    test "tasks of an unsampled scope are not counted" do
      assert detect(&Blog.list_posts_with_comments_async/0, sample_rate: 0.0) == []
      assert :ets.info(Nplusone.Calls, :size) == 0
    end

    test "a plug scope in a spawned process joins the caller's scope" do
      error =
        assert_raise Nplusone.Error, fn ->
          Nplusone.assert_no_n_plus_one(
            fn ->
              Task.async(fn ->
                conn = Nplusone.Plug.call(Plug.Test.conn(:get, "/posts"), [])
                Blog.list_posts_with_comments()
                Plug.Conn.send_resp(conn, 200, "ok")
              end)
              |> Task.await()
            end,
            label: "outer"
          )
        end

      assert Exception.message(error) =~ "in outer"
    end

    test "a job in a spawned process only joins an explicit scope" do
      # An open plug scope in the parent, as left by a request that raised.
      Nplusone.Plug.call(Plug.Test.conn(:get, "/boom"), [])

      log =
        capture_log(fn ->
          Task.async(fn ->
            :telemetry.span([:oban, :job], %{job: %{worker: "W"}}, fn ->
              {Blog.list_posts_with_comments(), %{}}
            end)
          end)
          |> Task.await()
        end)

      assert log =~ "in Oban job W"
    end

    test "the sweep removes rows whose scope is gone" do
      dead = spawn(fn -> :ok end)
      ref = make_ref()
      Process.sleep(10)
      Nplusone.Store.record({dead, ref}, {MyApp.Repo, "SELECT 1", nil}, 1, nil)

      Nplusone.scope(fn ->
        Task.await(Task.async(fn -> Repo.query!("SELECT 2") end))
        Nplusone.Store.sweep()
        assert [{{_live_ref, {_, "SELECT 2", _}, _}, 1, _, _}] = :ets.tab2list(Nplusone.Calls)
      end)

      assert :ets.info(Nplusone.Calls, :size) == 0
    end
  end
end
