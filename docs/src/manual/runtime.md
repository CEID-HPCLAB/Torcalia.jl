# Runtime Engine

## Initialization and Shutdown

```@docs
Torcalia.init(::Function)
```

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
