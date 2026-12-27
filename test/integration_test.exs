defmodule Nplusone.IntegrationTest do
  use ExUnit.Case
  use Oban.Testing, repo: MyApp.Repo

  import ExUnit.CaptureLog
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias Ecto.Adapters.SQL.Sandbox
  alias MyApp.{Comment, Post, Repo}

  @endpoint MyAppWeb.Endpoint

  setup do
    :ok = Sandbox.checkout(Repo)

    for i <- 1..3 do
      post = Repo.insert!(%Post{title: "post #{i}"})
      Repo.insert!(%Comment{body: "comment #{i}", post_id: post.id})
    end

    :ok
  end

  describe "LiveView" do
    test "assert_no_n_plus_one sees the connected mount in the LiveView process" do
      assert {:ok, _view, _html} =
               Nplusone.assert_no_n_plus_one(fn -> live(build_conn(), "/posts") end)

      error =
        assert_raise Nplusone.Error, fn ->
          Nplusone.assert_no_n_plus_one(fn ->
            live(build_conn(), "/posts?n1=connected_mount")
          end)
        end

      assert Exception.message(error) =~ "ran 3 times"
    end

    test "a handle_event is its own scope" do
      {:ok, view, _html} = live(build_conn(), "/posts")

      assert capture_log(fn -> render_click(view, "reload", %{}) end) == ""
      log = capture_log(fn -> render_click(view, "reload", %{"n1" => "true"}) end)

      assert log =~
               ~s|N+1 query: ran 3 times with different params in MyAppWeb.PostsLive.handle_event "reload"|

      assert log =~ "test/support/blog.ex:"
    end

    test "assert_no_n_plus_one around render_click checks the event in the LiveView process" do
      {:ok, view, _html} = live(build_conn(), "/posts")
      Nplusone.assert_no_n_plus_one(fn -> render_click(view, "reload", %{}) end)

      assert_raise Nplusone.Error, fn ->
        Nplusone.assert_no_n_plus_one(fn -> render_click(view, "reload", %{"n1" => "true"}) end)
      end
    end

    test "assign_async work is counted while an explicit scope is open" do
      error =
        assert_raise Nplusone.Error, fn ->
          Nplusone.assert_no_n_plus_one(fn ->
            {:ok, view, _html} = live(build_conn(), "/posts?async=n1")
            render_async(view)
          end)
        end

      assert Exception.message(error) =~ "list_posts_with_comments"
    end

    test "the disconnected mount is part of the request's plug scope" do
      log = capture_log(fn -> get(build_conn(), "/posts?n1=mount") end)
      assert log =~ "N+1 query: ran 3 times with different params in GET /posts"
      assert capture_log(fn -> get(build_conn(), "/posts?n1=connected_mount") end) == ""
    end
  end

  describe "LiveDashboard page" do
    test "lists recent N+1 queries and clears them" do
      Nplusone.attach(event_prefix: [:my_app, :repo], dashboard: true)

      try do
        capture_log(fn ->
          Nplusone.scope(&MyApp.Blog.list_posts_with_comments/0, label: "posts report")
        end)

        {:ok, view, html} = live(build_conn(), "/dashboard/nplusone")
        assert html =~ "posts report"
        assert html =~ "test/support/blog.ex:"
        assert html =~ "AS c0 WHERE (c0."
        assert html =~ "comments is loaded one post_id at a time"

        html = view |> element("button", "Clear") |> render_click()
        refute html =~ "posts report"
      after
        Nplusone.Store.clear_recent()
        Nplusone.attach(event_prefix: [:my_app, :repo])
      end
    end

    test "nothing is kept without dashboard: true" do
      capture_log(fn -> Nplusone.scope(&MyApp.Blog.list_posts_with_comments/0) end)
      assert Nplusone.Store.recent() == []
    end
  end

  describe "Oban" do
    @describetag :postgres

    test "a job is a scope" do
      log = capture_log(fn -> assert :ok = perform_job(MyApp.CommentsWorker, %{n1: true}) end)
      assert log =~ "in Oban job MyApp.CommentsWorker"

      assert capture_log(fn -> perform_job(MyApp.CommentsWorker, %{n1: false}) end) == ""
    end

    test "assert_no_n_plus_one around perform_job raises" do
      assert_raise Nplusone.Error, fn ->
        Nplusone.assert_no_n_plus_one(fn -> perform_job(MyApp.CommentsWorker, %{n1: true}) end)
      end
    end
  end
end
