# Runtime Engine

## Initialization and Shutdown

```@docs
Torcalia.init(::Function)
```

## Threads and Roles

Every MPI process of a `Torcalia` application runs the same script with the same number of Julia threads, ``T``. The runtime assigns a fixed role to each thread, based on its thread ID:

- **Single MPI process.** All ``T`` threads are worker threads, and no MPI communication takes place. Hence, `num_local_workers()` returns ``T``.

- **Multiple MPI processes.** The thread with the highest ID (thread ``T``) of each process is its *manager thread*, which handles the MPI communication of the process, i.e., incoming tasks, task results, and work-stealing requests. The manager thread does not execute tasks or callbacks: it hands the synchronous callbacks of remote tasks over to worker threads (see [Callback Functions](tasks.md#Callback-Functions)). The remaining ``T - 1`` threads are worker threads, so `num_local_workers()` returns ``T - 1``.

On `MPI rank 0`, thread `1` runs `func`, the primary application task. It executes other tasks only while `func` waits for them. When `func` returns, the runtime shuts down.

!!! info "Important"
    A call to `wait` does not block the calling thread. While the tasks it waits for are pending, the thread executes other ready tasks of its MPI process, and it sleeps only when no task is ready (see `TORCALIA_BLOCKTIME` in [Configuration](configuration.md)). This holds for every task that calls `wait`, including the primary application task and nested tasks.

!!! warning
    Since Julia `1.12`, the `--threads=N` option also starts one *interactive* thread, which `Torcalia` does not support. Always launch Julia with `--threads=N,0`. Moreover, each MPI process needs at least two threads when `Torcalia` runs with multiple MPI processes. If either requirement is not met, `init` reports the problem and stops (see [Troubleshooting](../troubleshooting.md)).

## Low-level Application Setup

!!! warning
    The following functions are used internally by `init(func)`, which calls them in this order, and they are documented for reference only. Applications should not call them directly.

```@docs
Torcalia.init()
Torcalia.launch
Torcalia.finalize
```

## Runtime Queries

```@docs
Torcalia.node_id
Torcalia.num_nodes
Torcalia.num_workers
Torcalia.num_local_workers
Torcalia.worker_local_id
Torcalia.worker_id
```

!!! tip
    For usage examples of the runtime query routines provided by `Torcalia`, see [this example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/worker-management/query.jl).

## Utilities

```@docs
Torcalia.gettime
```
