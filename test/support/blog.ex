defmodule MyApp.Repo do
  @moduledoc false
  use Ecto.Repo, otp_app: :nplusone, adapter: Ecto.Adapters.Postgres
end

defmodule MyApp.Post do
  @moduledoc false
  use Ecto.Schema

  schema "posts" do
    field(:title, :string)
    has_many(:comments, MyApp.Comment)
  end
end

defmodule MyApp.Comment do
  @moduledoc false
  use Ecto.Schema

  schema "comments" do
    field(:body, :string)
    belongs_to(:post, MyApp.Post)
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
