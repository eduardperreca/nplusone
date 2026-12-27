defmodule MyAppWeb.PostsLive do
  @moduledoc false
  use Phoenix.LiveView

  alias MyApp.Blog

  @impl true
  def mount(params, _session, socket) do
    posts =
      if params["n1"] == "mount" or (connected?(socket) and params["n1"] == "connected_mount"),
        do: Blog.list_posts_with_comments(),
        else: Blog.list_posts_preloaded()

    socket = assign(socket, posts: posts)

    socket =
      if params["async"] == "n1",
        do:
          assign_async(socket, :async_posts, fn ->
            {:ok, %{async_posts: Blog.list_posts_with_comments()}}
          end),
        else: socket

    {:ok, socket}
  end

  @impl true
  def handle_event("reload", %{"n1" => "true"}, socket),
    do: {:noreply, assign(socket, posts: Blog.list_posts_with_comments())}

  def handle_event("reload", _params, socket),
    do: {:noreply, assign(socket, posts: Blog.list_posts_preloaded())}

  @impl true
  def render(assigns) do
    ~H"""
    <p :for={post <- @posts}>{post.title}</p>
    """
  end
end

defmodule MyAppWeb.Router do
  @moduledoc false
  use Phoenix.Router
  import Phoenix.LiveView.Router
  import Phoenix.LiveDashboard.Router

  pipeline :browser do
    plug :fetch_session
    plug :fetch_query_params
  end

  scope "/" do
    pipe_through :browser
    live "/posts", MyAppWeb.PostsLive
    live_dashboard "/dashboard", additional_pages: [nplusone: Nplusone.DashboardPage]
  end
end

defmodule MyAppWeb.Endpoint do
  @moduledoc false
  use Phoenix.Endpoint, otp_app: :nplusone

  @session [store: :cookie, key: "_nplusone", signing_salt: "nplusone"]

  socket "/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session]]

  plug Plug.Session, @session
  plug Nplusone.Plug
  plug MyAppWeb.Router
end

defmodule MyApp.CommentsWorker do
  @moduledoc false
  use Oban.Worker

  @impl true
  def perform(%Oban.Job{args: %{"n1" => n1}}) do
    if n1, do: MyApp.Blog.list_posts_with_comments(), else: MyApp.Blog.list_posts_preloaded()
    :ok
  end
end

defmodule MyApp.ObanMigration do
  @moduledoc false
  use Ecto.Migration

  def up, do: Oban.Migration.up()
  def down, do: Oban.Migration.down()
end
