Application.put_env(:nplusone, MyApp.Repo,
  url: System.get_env("DATABASE_URL", "ecto://postgres:postgres@localhost:5443/nplusone_test"),
  pool: Ecto.Adapters.SQL.Sandbox,
  stacktrace: true,
  log: false
)

Application.put_env(:nplusone, MyAppWeb.Endpoint,
  secret_key_base: String.duplicate("nplusone", 8),
  live_view: [signing_salt: "nplusone"],
  pubsub_server: MyApp.PubSub,
  server: false
)

Application.put_env(:nplusone, Oban, repo: MyApp.Repo, testing: :manual)

_ = Ecto.Adapters.Postgres.storage_down(MyApp.Repo.config())
:ok = Ecto.Adapters.Postgres.storage_up(MyApp.Repo.config())

{:ok, _} = MyApp.Repo.start_link()

MyApp.Repo.query!("CREATE TABLE posts (id bigserial PRIMARY KEY, title text)")

MyApp.Repo.query!(
  "CREATE TABLE comments (id bigserial PRIMARY KEY, body text, post_id bigint REFERENCES posts)"
)

Ecto.Migrator.up(MyApp.Repo, 1, MyApp.ObanMigration, log: false)

{:ok, _} =
  Supervisor.start_link(
    [
      {Phoenix.PubSub, name: MyApp.PubSub},
      MyAppWeb.Endpoint,
      {Oban, Application.fetch_env!(:nplusone, Oban)}
    ],
    strategy: :one_for_one
  )

Ecto.Adapters.SQL.Sandbox.mode(MyApp.Repo, :manual)
Nplusone.attach(event_prefix: [:my_app, :repo])
Nplusone.ExUnit.start()

Logger.configure(level: :warning)
ExUnit.start()
