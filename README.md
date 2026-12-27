[English](README.md) | [Português (Brasil)](README.pt-BR.md)

# Skeleton Service

Skeleton Service helps you write the services of your application.
A service is an action or event that the application performs: creating a user
account, updating a profile, logging in or out, and so on.

Each service is a pipeline on top of `Ecto.Multi`: the database steps run in a
transaction and the side effects run after it.

```
begin_transaction → run/3 ... → commit_transaction → run/2 · enqueue/2 → return
                    └─ inside the transaction ─┘     └ only on success ┘
```

## Installation

```elixir
# mix.exs
def deps do
  [
    {:skeleton_service, "~> 3.1"}
    # or, straight from the default branch:
    # {:skeleton_service, github: "skeleton-elixir/skeleton_service"}
  ]
end
```

The application needs an Ecto repository and the database driver (for example,
`postgrex`).

## Configuration

```elixir
# config/config.exs
config :skeleton_service, repo: App.Repo # default repository
```

Optionally, create a base module with what all your services share:

```elixir
# lib/app/service.ex
defmodule App.Service do
  import Skeleton.Service, only: [run: 3]

  defmacro __using__(opts) do
    quote do
      use Skeleton.Service, unquote(opts)

      import App.Service
      import Ecto.{Changeset, Query}

      alias App.Repo
    end
  end

  # Reusable steps
  def add_info(multi) do
    run(multi, :info, fn _service -> {:ok, "INFO"} end)
  end
end
```

## Writing services

```elixir
# lib/app/accounts/user_create.ex
defmodule App.Accounts.UserCreate do
  use App.Service

  alias App.Accounts
  alias App.Accounts.User

  defstruct params: %{}

  def perform(%__MODULE__{} = service) do
    service
    |> begin_transaction()
    |> run(:changeset, &changeset/1)
    |> run(:user, &create_user/1)
    |> add_info()
    |> commit_transaction()
    |> enqueue(&send_confirmation_code/1)
    |> return(:user)
  end

  defp changeset(service) do
    changeset =
      %User{}
      |> cast(service.params, [:name, :email])
      |> validate_required([:email])

    {:ok, changeset}
  end

  defp create_user(service), do: Repo.insert(service.changeset)

  defp send_confirmation_code(service) do
    Accounts.send_user_confirmation_code(service.user)
  end
end
```

```elixir
# lib/app/accounts/user_update.ex
defmodule App.Accounts.UserUpdate do
  use App.Service, repo: App.Repo # overrides the default repository

  @enforce_keys [:user, :params]
  defstruct user: nil, params: nil

  def perform(%__MODULE__{} = service) do
    service
    |> begin_transaction()
    |> run(:changeset, &changeset/1)
    |> run(:updated_user, &update_user/1)
    |> commit_transaction(timeout: 30_000)
    |> return(:updated_user)
  end

  defp changeset(service) do
    changeset =
      service.user
      |> cast(service.params, [:name])
      |> validate_required([:name])

    {:ok, changeset}
  end

  defp update_user(service), do: Repo.update(service.changeset)
end
```

## Exposing them through the context

```elixir
# lib/app/accounts.ex
defmodule App.Accounts do
  alias App.Accounts.{UserCreate, UserUpdate}

  def create_user(params) do
    UserCreate.perform(%UserCreate{params: params})
  end

  def update_user(user, params) do
    UserUpdate.perform(%UserUpdate{user: user, params: params})
  end

  def send_user_confirmation_code(user) do
    # send the email here
    {:ok, user}
  end
end
```

```elixir
{:ok, user} = App.Accounts.create_user(%{email: "email@example.com"})
{:ok, user} = App.Accounts.update_user(user, %{name: "New name"})
{:error, changeset} = App.Accounts.create_user(%{})
```

## Pipeline reference

| Function | Where it runs | What it does |
| --- | --- | --- |
| `begin_transaction(service)` | before | Turns the struct into an `Ecto.Multi` |
| `run(multi, name, fun)` | in the transaction | `fun` returns `{:ok, v}` or `{:error, reason}` |
| `commit_transaction(multi, opts \\ [])` | transaction | `repo.transaction(multi, opts)` |
| `run(result, fun)` | after the commit | Runs right away; the return value is ignored |
| `enqueue(result, fun)` | in the outermost `return` | Defers the execution |
| `return(result, name)` | end | `{:ok, service[name]}` or `{:error, value}` |

Step functions receive a map with the struct fields and the previous results.
Step names cannot repeat the struct fields.

## Caveats and limitations

* When you call a service inside a step of another one, propagate the error.
  Ignoring it makes Ecto raise `RuntimeError`.
* The `run/2` of a nested service runs before the outer service commits. Use
  `enqueue/2` for anything that depends on the commit.
* If an exception interrupts the pipeline and the process stays alive, the next
  services in that process do not run their enqueued tasks.
* Services called from inside an enqueued task do not run their own tasks.
* The queue lives in memory: there is no persistence and there are no retries.

## Claude skill

The library ships a Claude Code skill covering installation, API, examples,
testing and troubleshooting in `skills/skeleton-service-lib`. From the root of
your application, after `mix deps.get`:

```sh
mkdir -p .claude/skills
# symbolic link: follows the dependency's updates
ln -s ../../deps/skeleton_service/skills/skeleton-service-lib .claude/skills/skeleton-service-lib
# or, if you prefer, a copy (redo it on every update)
cp -R deps/skeleton_service/skills/skeleton-service-lib .claude/skills/
```

Use one of the two options. The skill comes with the `github:` dependency; the
3.1.0 release on Hex does not include it.

## Development

You need a local PostgreSQL. The connection can be adjusted with
`POSTGRES_HOST`, `POSTGRES_USERNAME` and `POSTGRES_PASSWORD`.

```sh
mix deps.get
mix test
mix docs
```

## License

MIT. See [LICENSE](LICENSE).
