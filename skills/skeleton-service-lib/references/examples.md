[English](examples.md) | [Português (Brasil)](examples.pt-BR.md)

# Examples

They use `App.Service` (see [SKILL.md](../SKILL.md)) and an `App.Accounts.User`
schema with the `name` and `email` fields.

## Update

```elixir
# lib/app/accounts/user_update.ex
defmodule App.Accounts.UserUpdate do
  use App.Service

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
    {:ok, service.user |> cast(service.params, [:name]) |> validate_required([:name])}
  end

  defp update_user(service), do: Repo.update(service.changeset)
end
```

The struct field is `:user`, which is why the step is called `:updated_user`.

## A service that calls another one

```elixir
# lib/app/accounts/user_register.ex
defmodule App.Accounts.UserRegister do
  use App.Service

  alias App.Accounts.UserUpdate

  defstruct params: %{}

  def perform(%__MODULE__{} = service) do
    service
    |> begin_transaction()
    |> run(:user, &insert_user/1)
    # the inner service's {:error, changeset} is propagated
    |> run(:named_user, &name_user/1)
    |> commit_transaction()
    |> enqueue(fn service -> send(self(), {:registered, service.named_user.id}) end)
    |> return(:named_user)
  end

  defp insert_user(service) do
    %App.Accounts.User{}
    |> cast(service.params, [:email])
    |> validate_required([:email])
    |> Repo.insert()
  end

  defp name_user(service) do
    UserUpdate.perform(%UserUpdate{user: service.user, params: %{name: service.params[:name]}})
  end
end
```

If `UserUpdate` fails, the inserted user is rolled back too.

## Context

```elixir
# lib/app/accounts.ex
defmodule App.Accounts do
  alias App.Accounts.{UserRegister, UserUpdate}

  def register_user(params), do: UserRegister.perform(%UserRegister{params: params})

  def update_user(user, params) do
    UserUpdate.perform(%UserUpdate{user: user, params: params})
  end
end
```

## Testing

Nothing special is needed: the queue is per process and the tasks run
synchronously inside `return/2`, so `assert_received` works right after the call.
Use `Ecto.Adapters.SQL.Sandbox` (Phoenix's `DataCase` works).

```elixir
# test/app/accounts/user_register_test.exs
defmodule App.Accounts.UserRegisterTest do
  use App.DataCase, async: true

  alias App.Accounts

  test "registers the user and runs the task" do
    assert {:ok, user} = Accounts.register_user(%{email: "a@example.com", name: "Ana"})
    assert user.name == "Ana"
    assert_received {:registered, id}
    assert id == user.id
  end

  test "an error in the inner service rolls everything back and discards the task" do
    assert {:error, changeset} = Accounts.register_user(%{email: "a@example.com"})
    assert changeset.errors[:name]
    refute_received {:registered, _}
    assert App.Repo.aggregate(App.Accounts.User, :count) == 0
  end
end
```
