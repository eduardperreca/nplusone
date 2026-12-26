defmodule MyApp.Repo do
  @moduledoc false
  # DB=postgres (default), mysql or sqlite picks the adapter for the test run.
  @db System.get_env("DB", "postgres")
  @adapter %{
    "postgres" => Ecto.Adapters.Postgres,
    "mysql" => Ecto.Adapters.MyXQL,
    "sqlite" => Ecto.Adapters.SQLite3
  }

  use Ecto.Repo, otp_app: :nplusone, adapter: Map.fetch!(@adapter, @db)

  def db, do: @db

  # Recompile when DB changes between runs.
  def __mix_recompile__?, do: System.get_env("DB", "postgres") != @db
end

defmodule MyApp.TestMigration do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:posts) do
      add(:title, :string)
    end

    create table(:comments) do
      add(:body, :string)
      add(:post_id, references(:posts))
    end
  end
end

defmodule MyApp.Post do
  @moduledoc false
  use Ecto.Schema

  schema "posts" do
    field :title, :string
    has_many :comments, MyApp.Comment
  end
end

defmodule MyApp.Comment do
  @moduledoc false
  use Ecto.Schema

  schema "comments" do
    field :body, :string
    belongs_to :post, MyApp.Post
  end
end

defmodule MyApp.Blog do
  @moduledoc false
  import Ecto.Query
  alias MyApp.{Comment, Post, Repo}

  def list_posts_with_comments do
    Post
    |> Repo.all()
    |> Enum.map(fn post -> %{post | comments: Repo.all(Ecto.assoc(post, :comments))} end)
  end

  def list_posts_with_comments_async do
    Post
    |> Repo.all()
    |> Task.async_stream(fn post -> {post, Repo.all(Ecto.assoc(post, :comments))} end)
    |> Enum.map(fn {:ok, {post, comments}} -> %{post | comments: comments} end)
  end

  def list_posts_with_comments_async_tail_call do
    Post
    |> Repo.all()
    |> Task.async_stream(fn post -> Repo.all(Ecto.assoc(post, :comments)) end)
    |> Enum.map(fn {:ok, comments} -> comments end)
  end

  def list_posts_preloaded do
    Post |> Repo.all() |> Repo.preload(:comments)
  end

  def list_comments_with_posts do
    Comment
    |> Repo.all()
    |> Enum.map(fn comment -> %{comment | post: Repo.get!(Post, comment.post_id)} end)
  end

  def first_post_titles(n) do
    id = Repo.one!(from(p in Post, select: min(p.id)))
    for _ <- 1..n, do: Repo.get!(Post, id).title
  end
end
