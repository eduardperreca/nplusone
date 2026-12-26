defmodule Mix.Tasks.Nplusone.InstallTest do
  use ExUnit.Case, async: true
  import Igniter.Test

  setup do
    project =
      test_project(
        files: %{
          ".formatter.exs" => """
          [
            inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"],
            locals_without_parens: [plug: 1, plug: 2]
          ]
          """,
          "lib/test/repo.ex" => """
          defmodule Test.Repo do
            use Ecto.Repo, otp_app: :test, adapter: Ecto.Adapters.Postgres
          end
          """,
          "lib/test_web/router.ex" => """
          defmodule TestWeb.Router do
            use Phoenix.Router
          end
          """,
          "lib/test_web/endpoint.ex" => """
          defmodule TestWeb.Endpoint do
            use Phoenix.Endpoint, otp_app: :test

            plug Plug.Parsers, parsers: [:urlencoded]
            plug TestWeb.Router
          end
          """,
          "config/config.exs" => """
          import Config
          import_config "\#{config_env()}.exs"
          """,
          "config/dev.exs" => """
          import Config
          config :test, Test.Repo, database: "test_dev"
          """,
          "config/test.exs" => """
          import Config
          config :test, Test.Repo, database: "test_test"
          """
        }
      )

    {:ok, project: project}
  end

  test "sets up config, the plug and the test helper", %{project: project} do
    project
    |> Igniter.compose_task("nplusone.install", [])
    |> assert_has_patch("config/dev.exs", """
    + |config :nplusone, attach: [event_prefix: [:test, :repo]]
    """)
    |> assert_has_patch("config/test.exs", """
    + |config :nplusone, attach: [event_prefix: [:test, :repo]]
    """)
    |> assert_has_patch("lib/test_web/endpoint.ex", """
    + |  plug Nplusone.Plug
    """)
    |> assert_has_patch("config/dev.exs", """
    - |config :test, Test.Repo, database: "test_dev"
    + |config :nplusone, attach: [event_prefix: [:test, :repo]]
    + |config :test, Test.Repo, database: "test_dev", stacktrace: true
    """)
    |> assert_has_patch("test/test_helper.exs", """
    + |Nplusone.ExUnit.start()
    """)
  end

  test "running it twice changes nothing the second time", %{project: project} do
    project
    |> Igniter.compose_task("nplusone.install", [])
    |> apply_igniter!()
    |> Igniter.compose_task("nplusone.install", [])
    |> assert_unchanged()
  end
end
