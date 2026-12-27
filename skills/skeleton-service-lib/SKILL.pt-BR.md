---
name: skeleton-service-lib
description: Como instalar, configurar e usar a biblioteca Elixir skeleton_service (Skeleton.Service) - serviços como pipeline sobre Ecto.Multi com begin_transaction, run, enqueue, commit_transaction e return. Use ao adicionar a dependência skeleton_service, criar ou revisar um módulo com `use Skeleton.Service` (ou `use App.Service`), escrever testes de serviços, ou diagnosticar erros como "Repo required", "rollback is rolling back unexpectedly", "is already a member of the Ecto.Multi" ou tarefas enfileiradas que não executam.
---

[English](SKILL.md) | [Português (Brasil)](SKILL.pt-BR.md)

# Skeleton Service

Um **serviço** é um módulo que representa uma ação da aplicação (criar conta,
atualizar perfil). Ele recebe uma struct e encadeia etapas sobre `Ecto.Multi`:

```
begin_transaction → run/3 ... → commit_transaction → run/2 · enqueue/2 → return
                    └── dentro da transação ──┘      └─ só se deu certo ─┘
```

Este guia descreve a versão 3.1.0 (branch `master`). Antes de aplicar, confira a
versão instalada em `deps/skeleton_service/mix.exs`; outra versão principal pode
ter outra API.

## Referências

- [references/api.pt-BR.md](references/api.pt-BR.md): cada função, macro, opção e tipo.
- [references/examples.pt-BR.md](references/examples.pt-BR.md): serviços completos, aninhamento e testes.
- [references/troubleshooting.pt-BR.md](references/troubleshooting.pt-BR.md): erros comuns e limitações.

## Instalação

1. Adicione a dependência:

   ```elixir
   # mix.exs
   defp deps do
     [
       {:skeleton_service, github: "skeleton-elixir/skeleton_service"},
       # ou a versão publicada no Hex: {:skeleton_service, "~> 3.1"}
       {:ecto_sql, "~> 3.0"},
       {:postgrex, ">= 0.0.0"}
     ]
   end
   ```

   A biblioteca depende de `ecto_sql`; o driver do banco é da aplicação.

2. `mix deps.get`

3. Configure o repositório padrão, em `config/config.exs` (não em `runtime.exs`,
   pois o valor é lido na compilação):

   ```elixir
   config :skeleton_service, repo: App.Repo
   ```

4. (Recomendado) Crie o módulo base:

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

     # Etapa reutilizável por qualquer serviço
     def add_info(multi) do
       run(multi, :info, fn _service -> {:ok, "INFO"} end)
     end
   end
   ```

Não há processo para adicionar à árvore de supervisão nem migrations.

## Uso rápido

```elixir
defmodule App.Accounts.UserCreate do
  use App.Service

  alias App.Accounts.User

  defstruct params: %{}

  def perform(%__MODULE__{} = service) do
    service
    |> begin_transaction()
    |> run(:changeset, &changeset/1)
    |> run(:user, &create_user/1)
    |> commit_transaction()
    |> enqueue(&notify/1)
    |> return(:user)
  end

  defp changeset(service) do
    {:ok, %User{} |> cast(service.params, [:name, :email]) |> validate_required([:email])}
  end

  defp create_user(service), do: Repo.insert(service.changeset)

  defp notify(service), do: App.Mailer.welcome(service.user)
end

UserCreate.perform(%UserCreate{params: %{email: "a@example.com"}})
#=> {:ok, %App.Accounts.User{}} ou {:error, %Ecto.Changeset{}}
```

(`App.Mailer` representa um módulo da sua aplicação.)

## Convenções

- Um módulo por ação, nomeado `<Recurso><Ação>` (`UserCreate`, `UserUpdate`).
- Entrada em `defstruct`; use `@enforce_keys` no que for obrigatório.
- Função de entrada `perform/1` (convenção, a biblioteca não a exige).
- Etapas em funções privadas que devolvem `{:ok, v}` ou `{:error, motivo}`.
- O contexto (`App.Accounts`) monta a struct e chama `perform/1`.
- E-mail, webhooks e outros efeitos externos vão em `enqueue/2`, nunca em `run/3`.
- O último passo é sempre `return/2`; sem ele a fila do processo não é encerrada.

## Regras que evitam bugs

1. Sempre termine o pipeline com `return/2`.
2. Nome de etapa não pode repetir campo da struct nem etapa anterior.
3. Ao chamar um serviço dentro de `run/3`, propague o `{:error, _}` dele.
4. Não levante exceção de propósito no pipeline: devolva `{:error, _}`.
5. Não chame serviços de dentro de uma tarefa enfileirada se eles usam `enqueue/2`.
6. Não envolva um serviço em `Repo.transaction/1` se ele usa `enqueue/2`.

## Instalar esta skill na aplicação

A partir da raiz da aplicação:

```sh
mkdir -p .claude/skills
# link simbólico: acompanha as atualizações da dependência
ln -s ../../deps/skeleton_service/skills/skeleton-service-lib .claude/skills/skeleton-service-lib
# ou cópia: pode ser versionada, mas precisa ser refeita a cada atualização
cp -R deps/skeleton_service/skills/skeleton-service-lib .claude/skills/
```

O link só resolve depois de `mix deps.get`. A skill vem na dependência por
`github:`; a versão 3.1.0 do Hex **não** a inclui.
