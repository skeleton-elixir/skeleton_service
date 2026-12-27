[English](troubleshooting.md) | [Português (Brasil)](troubleshooting.pt-BR.md)

# Common errors and limitations

## Error messages

| Symptom | Cause | Fix |
| --- | --- | --- |
| `Repo required` at compile time | No `:repo` in `use` nor in the config | `config :skeleton_service, repo: App.Repo` in `config.exs` |
| Old repository after changing the config | Value read at compile time | `mix compile --force` |
| `:user is already a member of the Ecto.Multi` | Step named after a field or another step | Rename the step |
| `expected Ecto.Multi callback named ... to return either {:ok, value} or {:error, value}` | A `run/3` step returned something else | Wrap it in `{:ok, _}` |
| `operation :rollback is rolling back unexpectedly` | The inner service failed and the outer step returned `{:ok, _}` | Propagate the `{:error, _}` |
| `FunctionClauseError` in `run/2`, `enqueue/2` or `return/2` with `{:error, :rollback}` or `{:error, x}` | A result that did not come from `commit_transaction` | Pass the `commit_transaction` result along without transforming it |
| `no function clause matching` when matching `%__MODULE__{}` in a step | The step receives a map | Use `defp step(service)` |
| Error ignored in `run/2` | The return value of `run/2` is discarded | Do what can fail in `run/3` |
| Tasks do not run, with no error | Queue leaked in the process (see below) or missing `return/2` | End with `return/2`; avoid exceptions |

## Known limitations (3.1.0)

1. **The queue leaks after an exception.** An exception in a step, `run/2` or task
   does not stop the queue. If the process survives (`rescue`, a long-running
   process such as a GenServer or a LiveView that catches it), the next services
   consider themselves nested and their tasks **never run**. Workaround, only in
   the code that catches the exception of the outermost service:

   ```elixir
   try do
     UserRegister.perform(service)
   rescue
     error ->
       # only when this is the outermost service of the process
       Skeleton.Service.TaskQueue.stop()
       reraise error, __STACKTRACE__
   end
   ```

   `stop/0` fails if the queue does not exist (exception before
   `begin_transaction`).

2. **A service called inside an enqueued task** does not run its own tasks.

3. **A service inside `Repo.transaction/1`.** The tasks run in `return/2`, before
   the outer commit, even if there is a rollback afterwards. If the service fails
   in there, `Repo.transaction/1` returns `{:error, :rollback}`.

4. **The `run/2` of a nested service** runs before the outer service commits.

5. **In-memory queue.** No persistence, retries or asynchronous execution. For
   delivery guarantees, write a job (Oban, for example) in a `run/3` step.

6. **`:global` in a cluster** (risk inferred from the code, not reproduced): the
   queue name uses `inspect(self())`, which can be the same across nodes.
