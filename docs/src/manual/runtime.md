# Runtime Engine

## Initialization and Shutdown

```julia
init(func::Function; MPI_finalize::Bool = true)
```

Initializes the `Torcalia` runtime and launches `func` as the primary application task on the main thread of the MPI process with rank 0 (master process). When `func` completes, the runtime shuts down. If `MPI_finalize` is `true` (the default), the underlying MPI environment is also finalized; otherwise, MPI remains active. This allows the library to be initialized and shut down multiple times within the same application. For further details, see [this example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/mpi_interoperability.jl).

## Low-level Application Setup

!!! warning
    The following functions are used internally by `init(func)`, which calls them in this order, and they are documented for reference only. Applications should not call them directly.

```julia
init()
```

Initializes the runtime environment of `Torcalia`. If launching with multiple MPI processes, the last thread of each MPI process is reserved for the manager thread.

```julia
launch(func::Function)
```

Launches the application's main function `func` (i.e., the *top-level* task) on the main thread of the master node (`MPI rank 0`) and starts worker threads to handle the execution of incoming tasks.

```julia
finalize(MPI_finalize::Bool)
```

Finalizes the `Torcalia` runtime environment. If `MPI_finalize` is `true`, it also finalizes the MPI environment.

!!! note
    If the `Torcalia` runtime was launched with DSM support (on the `ArgoDSM` branch), calling `finalize` also shuts down the `ArgoDSM` system and releases its associated resources.

## Runtime Queries

```julia
node_id()::Int
```

Returns the rank of the calling MPI process.

```julia
num_nodes()::Int
```

Returns the total number of MPI processes used by the `Torcalia` runtime.

```julia
num_workers()::Int
```

Returns the total number of worker threads used by the `Torcalia` runtime.

```julia
num_local_workers()::Int
```

Returns the number of worker threads per MPI process.

```julia
worker_local_id()::Int
```

Returns the ID of the calling worker thread within its MPI process.

```julia
worker_id()::Int
```

Returns the global ID of the calling worker thread across all MPI processes.

!!! note
    When `Torcalia` is launched with ``N`` MPI processes, each running ``T`` worker threads, calling `worker_id` from the ``k``-th worker thread of the MPI process with rank ``r`` returns ``r`` * ``T`` + ``k``, where ``0 \leq r < N`` and ``1 \leq k \leq T``.

    For example, with ``2`` MPI processes and ``4`` worker threads per process, calling `worker_id` from the third worker thread on `MPI rank 1` returns ``1 * 4 + 3 = 7``.

!!! tip
    For usage examples of the runtime query routines provided by `Torcalia`, see [this example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/worker-management/query.jl).
