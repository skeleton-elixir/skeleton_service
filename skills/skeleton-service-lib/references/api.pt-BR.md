[English](api.md) | [Português (Brasil)](api.pt-BR.md)

# Referência da API

## `use Skeleton.Service, opts`

| Opção | Padrão | Descrição |
| --- | --- | --- |
| `:repo` | `config :skeleton_service, :repo` | Repositório usado em `commit_transaction` |

Sem repositório em nenhum dos dois lugares, a compilação falha com
`RuntimeError: Repo required`. O valor é fixado na compilação: depois de mudar a
configuração, rode `mix compile --force`.

```elixir
use Skeleton.Service
use Skeleton.Service, repo: App.ReportingRepo
```

A macro define no módulo (todas públicas): `begin_transaction/1`, `run/3`,
`run/2`, `enqueue/2`, `commit_transaction/1`, `commit_transaction/2` e
`return/2`, além dos atributos `@module` e `@repo`.

A biblioteca não define behaviour nem callbacks.

## Funções do pipeline

### `begin_transaction(service)`

Recebe a struct do serviço e devolve um `Ecto.Multi`. Cada campo vira uma etapa
que devolve o próprio valor. Também cria a fila de tarefas do processo, se não
existir. Nada toca o banco ainda. Só aceita structs.

### O mapa `service`

É o que as funções recebem (não é a struct, então `%__MODULE__{}` não casa):

- campos da struct;
- resultado de cada etapa anterior, pelo nome;
- `:queue_pid` e `:queue_started_here?` (internos, não altere).

### `run(multi, nome, fun)`

Etapa **dentro** da transação. `fun.(service)` deve devolver `{:ok, valor}` ou
`{:error, motivo}`; qualquer outro retorno levanta `RuntimeError`. `{:error, _}`
desfaz a transação e pula o restante.

### `commit_transaction(multi, opts \\ [])`

Executa `repo.transaction(multi, opts)`. `opts` vai direto para o Ecto
(`timeout: 30_000`, por exemplo). Devolve `{:ok, service}` ou
`{:error, etapa, valor, mudancas}`.

### `run(resultado, fun)`

Roda `fun.(service)` imediatamente se o resultado for `{:ok, service}`. O retorno
é **ignorado**, inclusive `{:error, _}`. Em caso de erro, `fun` não é chamada.
Exceções sobem para o chamador, com a transação já confirmada.

### `enqueue(resultado, fun)`

Guarda `{fun, service}` se o resultado for sucesso. As funções rodam no
`return/2` do serviço mais externo, no mesmo processo, em ordem de
enfileiramento. Retornos são ignorados. Não é assíncrono nem persistente. Só
pode ser usado depois de `commit_transaction`.

### `return(resultado, nome)`

| Entrada | Saída | Fila (se este serviço a criou) |
| --- | --- | --- |
| sucesso | `{:ok, service[nome]}` (`nil` se a chave não existir) | executada e encerrada |
| erro | `{:error, valor_da_etapa}` | descartada e encerrada |

## `Skeleton.Service` (funções do módulo)

`begin_transaction/2`, `run/3`, `run/2`, `enqueue/2`, `commit_transaction/3` e
`return/2` são públicas e usadas pelas funções injetadas. Nos serviços, prefira
as injetadas. `commit_transaction/3` recebe `(multi, repo, opts)`.

Tipos: `Skeleton.Service.service/0` (mapa) e
`Skeleton.Service.transaction_result/0` (disponíveis a partir da documentação
adicionada após a 3.1.0 do Hex).

## `Skeleton.Service.Config`

- `repo/0`: repositório configurado ou `nil`.
- `config(key, default \\ nil)`: `Application.get_env(:skeleton_service, key, default)`.

## `Skeleton.Service.TaskQueue`

Uso interno: um `Agent` por processo, registrado em `:global`.

| Função | Efeito |
| --- | --- |
| `start_link/0` | Cria a fila do processo (`{:error, {:already_started, pid}}` se existir) |
| `enqueue(fun, mapa)` | Acrescenta ao fim |
| `tasks/0` | Lista `[{fun, mapa}]` |
| `perform/0` | Executa em ordem e encerra |
| `stop/0` | Encerra descartando |

Todas, exceto `start_link/0`, exigem a fila criada.
