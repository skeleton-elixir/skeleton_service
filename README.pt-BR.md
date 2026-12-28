[English](README.md) | [Português (Brasil)](README.pt-BR.md)

# Skeleton Service

O Skeleton Service é um facilitador para a criação de serviços na sua aplicação.
Um serviço é uma ação ou evento que a aplicação executa: criar uma conta de
usuário, atualizar um perfil, fazer login ou logout etc.

Cada serviço é um pipeline sobre `Ecto.Multi`: as etapas de banco rodam em uma
transação e os efeitos colaterais rodam depois dela.

```
begin_transaction → run/3 ... → commit_transaction → run/2 · enqueue/2 → return
                    └── dentro da transação ──┘      └─ só se deu certo ─┘
```

## Instalação

```elixir
# mix.exs
def deps do
  [
    {:skeleton_service, "~> 3.1"}
    # ou, direto da branch padrão:
    # {:skeleton_service, github: "skeleton-elixir/skeleton_service"}
  ]
end
```

A aplicação precisa de um repositório Ecto e do driver do banco (por exemplo,
`postgrex`).

## Configuração

```elixir
# config/config.exs
config :skeleton_service, repo: App.Repo # repositório padrão
```

Opcionalmente, crie um módulo base com o que todos os serviços compartilham:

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

  # Etapas reutilizáveis
  def add_info(multi) do
    run(multi, :info, fn _service -> {:ok, "INFO"} end)
  end
end
```

## Criando serviços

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
  use App.Service, repo: App.Repo # sobrescreve o repositório padrão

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

## Expondo pelo contexto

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
    # envie o e-mail aqui
    {:ok, user}
  end
end
```

```elixir
{:ok, user} = App.Accounts.create_user(%{email: "email@example.com"})
{:ok, user} = App.Accounts.update_user(user, %{name: "Novo nome"})
{:error, changeset} = App.Accounts.create_user(%{})
```

## Referência do pipeline

| Função | Onde roda | O que faz |
| --- | --- | --- |
| `begin_transaction(service)` | antes | Converte a struct em `Ecto.Multi` |
| `run(multi, nome, fun)` | na transação | `fun` devolve `{:ok, v}` ou `{:error, motivo}` |
| `commit_transaction(multi, opts \\ [])` | transação | `repo.transaction(multi, opts)` |
| `run(resultado, fun)` | após o commit | Executa na hora; o retorno é ignorado |
| `enqueue(resultado, fun)` | no `return` externo | Adia a execução |
| `return(resultado, nome)` | fim | `{:ok, service[nome]}` ou `{:error, valor}` |

As funções das etapas recebem um mapa com os campos da struct e os resultados
anteriores. Os nomes das etapas não podem repetir os campos da struct.

## Cuidados e limitações

* Ao chamar um serviço dentro de uma etapa de outro, propague o erro. Ignorá-lo
  faz o Ecto levantar `RuntimeError`.
* O `run/2` de um serviço aninhado roda antes do commit do serviço externo. Use
  `enqueue/2` para o que depende do commit.
* Se uma exceção interromper o pipeline e o processo continuar vivo, os próximos
  serviços nesse processo não executam as tarefas enfileiradas.
* Serviços chamados de dentro de uma tarefa enfileirada não executam as próprias
  tarefas.
* A fila fica em memória: não há persistência nem novas tentativas.

## Skill para o Claude

A biblioteca traz uma skill do Claude Code com instalação, API, exemplos, testes
e solução de problemas em `skills/skeleton-service-lib`. Na raiz da sua
aplicação, depois de `mix deps.get`:

```sh
mkdir -p .claude/skills
# link simbólico: acompanha as atualizações da dependência
ln -s ../../deps/skeleton_service/skills/skeleton-service-lib .claude/skills/skeleton-service-lib
# ou, se preferir, uma cópia (refaça a cada atualização)
cp -R deps/skeleton_service/skills/skeleton-service-lib .claude/skills/
```

Use uma das duas opções. A skill vem na dependência por `github:`; a versão 3.1.0
do Hex não a inclui.

## Desenvolvimento

É necessário um PostgreSQL local. A conexão pode ser ajustada com
`POSTGRES_HOST`, `POSTGRES_USERNAME` e `POSTGRES_PASSWORD`.

```sh
mix deps.get
mix test
mix docs
```

## Licença

MIT. Veja [LICENSE](LICENSE).
