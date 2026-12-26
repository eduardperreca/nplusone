defmodule NplusoneTest do
  use ExUnit.Case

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
    assert d.query =~ ~s|WHERE (c0."post_id" = $1)|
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

    assert detect(&Blog.list_posts_with_comments/0, allow: [~s|FROM "comments"|]) == []
    assert [_] = detect(&Blog.list_posts_with_comments/0, allow: [{MyApp.Blog, :other}])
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
end
