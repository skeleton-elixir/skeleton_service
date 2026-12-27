[English](troubleshooting.md) | [Português (Brasil)](troubleshooting.pt-BR.md)

# Erros comuns e limitações

## Mensagens de erro

| Sintoma | Causa | Solução |
| --- | --- | --- |
| `Repo required` na compilação | Sem `:repo` no `use` nem na config | `config :skeleton_service, repo: App.Repo` em `config.exs` |
| Repositório antigo após mudar a config | Valor lido na compilação | `mix compile --force` |
| `:user is already a member of the Ecto.Multi` | Etapa com o nome de um campo ou de outra etapa | Renomeie a etapa |
| `expected Ecto.Multi callback named ... to return either {:ok, value} or {:error, value}` | Etapa de `run/3` devolveu outra coisa | Envolva em `{:ok, _}` |
| `operation :rollback is rolling back unexpectedly` | Serviço interno falhou e a etapa externa devolveu `{:ok, _}` | Propague o `{:error, _}` |
| `FunctionClauseError` em `run/2`, `enqueue/2` ou `return/2` com `{:error, :rollback}` ou `{:error, x}` | Resultado que não veio de `commit_transaction` | Passe o resultado de `commit_transaction` adiante sem transformá-lo |
| `no function clause matching` ao casar `%__MODULE__{}` na etapa | A etapa recebe um mapa | Use `defp etapa(service)` |
| Erro ignorado em `run/2` | O retorno de `run/2` é descartado | Faça o que pode falhar em `run/3` |
| Tarefas não executam, sem erro | Fila vazada no processo (ver abaixo) ou `return/2` ausente | Termine com `return/2`; evite exceções |

## Limitações conhecidas (3.1.0)

1. **Fila vaza após exceção.** Exceção em etapa, `run/2` ou tarefa não encerra a
   fila. Se o processo sobreviver (`rescue`, processo de longa duração como
   GenServer ou LiveView com captura), os próximos serviços se consideram
   aninhados e suas tarefas **nunca rodam**. Contorno, somente no código que
   captura a exceção do serviço mais externo:

   ```elixir
   try do
     UserRegister.perform(service)
   rescue
     error ->
       # só quando este for o serviço mais externo do processo
       Skeleton.Service.TaskQueue.stop()
       reraise error, __STACKTRACE__
   end
   ```

   `stop/0` falha se a fila não existir (exceção antes de `begin_transaction`).

2. **Serviço chamado dentro de uma tarefa enfileirada** não executa as próprias
   tarefas.

3. **Serviço dentro de `Repo.transaction/1`.** As tarefas rodam no `return/2`,
   antes do commit externo, mesmo que depois haja rollback. Se o serviço falhar
   ali dentro, `Repo.transaction/1` devolve `{:error, :rollback}`.

4. **`run/2` de serviço aninhado** roda antes do commit do serviço externo.

5. **Fila em memória.** Sem persistência, repetição ou execução assíncrona. Para
   garantias de entrega, grave um job (Oban, por exemplo) em uma etapa `run/3`.

6. **`:global` em cluster** (risco deduzido do código, não reproduzido): o nome
   da fila usa `inspect(self())`, que pode coincidir entre nós.
