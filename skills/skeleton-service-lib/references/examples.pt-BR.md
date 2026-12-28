[English](examples.md) | [Português (Brasil)](examples.pt-BR.md)

# Exemplos

Usam `App.Service` (ver [SKILL.pt-BR.md](../SKILL.pt-BR.md)) e um schema `App.Accounts.User` com os
campos `name` e `email`.

## Atualização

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

O campo da struct é `:user`, por isso a etapa se chama `:updated_user`.

## Serviço que chama outro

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
    # o {:error, changeset} do serviço interno é propagado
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

Se `UserUpdate` falhar, o usuário inserido também é desfeito.

## Contexto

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

## Testes

Nada especial é necessário: a fila é por processo e as tarefas rodam de forma
síncrona dentro do `return/2`, então `assert_received` funciona logo depois da
chamada. Use o `Ecto.Adapters.SQL.Sandbox` (o `DataCase` do Phoenix serve).

```elixir
# test/app/accounts/user_register_test.exs
defmodule App.Accounts.UserRegisterTest do
  use App.DataCase, async: true

  alias App.Accounts

  test "registra o usuário e executa a tarefa" do
    assert {:ok, user} = Accounts.register_user(%{email: "a@example.com", name: "Ana"})
    assert user.name == "Ana"
    assert_received {:registered, id}
    assert id == user.id
  end

  test "erro no serviço interno desfaz tudo e descarta a tarefa" do
    assert {:error, changeset} = Accounts.register_user(%{email: "a@example.com"})
    assert changeset.errors[:name]
    refute_received {:registered, _}
    assert App.Repo.aggregate(App.Accounts.User, :count) == 0
  end
end
```
