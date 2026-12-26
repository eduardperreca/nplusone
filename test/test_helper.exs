Application.put_env(:nplusone, MyApp.Repo,
  url: System.get_env("DATABASE_URL", "ecto://postgres:postgres@localhost:5443/nplusone_test"),
  pool: Ecto.Adapters.SQL.Sandbox,
  stacktrace: true,
  log: false
)

_ = Ecto.Adapters.Postgres.storage_up(MyApp.Repo.config())
{:ok, _} = MyApp.Repo.start_link()

MyApp.Repo.query!("DROP TABLE IF EXISTS comments, posts")
MyApp.Repo.query!("CREATE TABLE posts (id bigserial PRIMARY KEY, title text)")

MyApp.Repo.query!(
  "CREATE TABLE comments (id bigserial PRIMARY KEY, body text, post_id bigint REFERENCES posts)"
)

Ecto.Adapters.SQL.Sandbox.mode(MyApp.Repo, :manual)
Nplusone.attach(event_prefix: [:my_app, :repo])

ExUnit.start()
