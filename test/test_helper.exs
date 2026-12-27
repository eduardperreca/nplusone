db = MyApp.Repo.db()

repo_config =
  case db do
    "postgres" ->
      [
        url:
          System.get_env("DATABASE_URL", "ecto://postgres:postgres@localhost:5443/nplusone_test")
      ]

    "mysql" ->
      [url: System.get_env("MYSQL_URL", "ecto://root:mysql@localhost:3307/nplusone_test")]

    "sqlite" ->
      [database: Path.join(System.tmp_dir!(), "nplusone_test.db")]
  end

Application.put_env(
  :nplusone,
  MyApp.Repo,
  repo_config ++ [pool: Ecto.Adapters.SQL.Sandbox, stacktrace: true, log: false]
)

Application.put_env(:nplusone, MyAppWeb.Endpoint,
  secret_key_base: String.duplicate("nplusone", 8),
  live_view: [signing_salt: "nplusone"],
  pubsub_server: MyApp.PubSub,
  server: false
)

# LiveDashboard's own search and limit forms have no id.
Application.put_env(:phoenix_live_view, :test_warnings, missing_form_id: :ignore)

Application.put_env(:nplusone, Oban, repo: MyApp.Repo, testing: :manual)

adapter = MyApp.Repo.__adapter__()
_ = adapter.storage_down(MyApp.Repo.config())
:ok = adapter.storage_up(MyApp.Repo.config())

{:ok, _} = MyApp.Repo.start_link()
Ecto.Migrator.up(MyApp.Repo, 1, MyApp.TestMigration, log: false)

# Oban's default engine needs Postgres.
if db == "postgres", do: Ecto.Migrator.up(MyApp.Repo, 2, MyApp.ObanMigration, log: false)

{:ok, _} =
  Supervisor.start_link(
    [
      {Phoenix.PubSub, name: MyApp.PubSub},
      MyAppWeb.Endpoint
      | if(db == "postgres", do: [{Oban, Application.fetch_env!(:nplusone, Oban)}], else: [])
    ],
    strategy: :one_for_one
  )

Ecto.Adapters.SQL.Sandbox.mode(MyApp.Repo, :manual)
Nplusone.attach(event_prefix: [:my_app, :repo])
Nplusone.ExUnit.start()

Logger.configure(level: :warning)
ExUnit.start(exclude: if(db == "postgres", do: [], else: [:postgres]))
