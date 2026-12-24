# Example Gallery

The [`examples/`](https://github.com/CEID-HPCLAB/Torcalia.jl/tree/main/examples) directory of the repository contains complete programs for every feature of `Torcalia`. Each program describes, in its header, what it demonstrates and how to launch it. See [Running the Examples](getting_started/installation.md#Running-the-Examples) for how to run them.

## Tasks and Futures

| Example | Description |
|:--------|:------------|
| [`master_worker.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/master_worker.jl) | Master-worker paradigm: rank 0 submits tasks and executes tasks while it waits. |
| [`submit_wait.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/submit_wait.jl) | The submit-wait pattern with `submit_wait`. |
| [`args.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/args.jl) | Positional and keyword arguments of tasks, retrieved with `input` and `kw_input`. |
| [`callback.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/callback.jl) | Callbacks invoked when tasks complete. |
| [`callback_reduction.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/callback_reduction.jl) | A reduction that accumulates task results in a callback. |
| [`task-dependencies/dependencies.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/task-dependencies/dependencies.jl) | A task that depends on the results of two other tasks. |
| [`task-dependencies/multilevel_dependencies.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/task-dependencies/multilevel_dependencies.jl) | Dependencies across several levels of tasks. |
| [`task-dependencies/nested_dependencies.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/task-dependencies/nested_dependencies.jl) | Dependencies between nested tasks. |
| [`nested_parallelism.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/nested_parallelism.jl) | Nested parallelism: recursive computation of a Fibonacci number. |

## Task Scheduling

| Example | Description |
|:--------|:------------|
| [`scheduling-policies/round-robin.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/scheduling-policies/round-robin.jl) | The default round-robin policy. |
| [`scheduling-policies/wrr.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/scheduling-policies/wrr.jl) | The weighted round-robin policy. |
| [`scheduling-policies/local.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/scheduling-policies/local.jl) | The local policy. |
| [`scheduling-policies/random.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/scheduling-policies/random.jl) | The random policy. |
| [`scheduling-policies/custom.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/scheduling-policies/custom.jl) | A user-defined distribution policy passed to `submit`. |
| [`scheduling-policies/set_policy.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/scheduling-policies/set_policy.jl) | Switching between policies at runtime with `set_scheduling_policy`. |
| [`task-prioritization/priority.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/task-prioritization/priority.jl) | Task priorities. |
| [`task-prioritization/priority_work_stealing.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/task-prioritization/priority_work_stealing.jl) | Task priorities with work stealing. |
| [`task_pinning.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/task_pinning.jl) | Tasks pinned to specific MPI processes. |
| [`work_stealing.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/work_stealing.jl) | Work stealing with an imbalanced workload. |

## Algorithmic Skeletons

| Example | Description |
|:--------|:------------|
| [`algorithmic-skeletons/map.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/map.jl) | `map`. |
| [`algorithmic-skeletons/map2.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/map2.jl) | `map` with multiple input iterables. |
| [`algorithmic-skeletons/starmap.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/starmap.jl) | `starmap`. |
| [`algorithmic-skeletons/reduce.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/reduce.jl) | `reduce` on vectors and matrices. |
| [`algorithmic-skeletons/map_reduce.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/map_reduce.jl) | `mapReduce`. |
| [`algorithmic-skeletons/filter.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/filter.jl) | `filter`. |
| [`algorithmic-skeletons/map_pairs.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/map_pairs.jl) | `mapPairs`. |
| [`algorithmic-skeletons/map_pairs_reduce.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/map_pairs_reduce.jl) | `mapPairsReduce`. |
| [`algorithmic-skeletons/scan.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/scan.jl) | Inclusive and exclusive `scan`. |
| [`algorithmic-skeletons/asynchronous/map_async.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/asynchronous/map_async.jl) | `map_async`. |
| [`algorithmic-skeletons/asynchronous/starmap_async.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/asynchronous/starmap_async.jl) | `starmap_async`. |
| [`algorithmic-skeletons/asynchronous/async_processing.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/asynchronous/async_processing.jl) | Overlapping computation with `map_async` and `starmap_async`. |

## SPMD and MPI

| Example | Description |
|:--------|:------------|
| [`spmd.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/spmd.jl) | The SPMD execution model with `spmd`. |
| [`spmd_bcast_reduce.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/spmd_bcast_reduce.jl) | `spmd` combined with MPI collective operations. |
| [`mpi_interoperability.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/mpi_interoperability.jl) | MPI operations within a `Torcalia` application, and initializing the runtime more than once. |
| [`mpi-shared-memory/shm_win.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/mpi-shared-memory/shm_win.jl) | MPI shared-memory windows. |
| [`mpi-shared-memory/shm_win_2d.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/mpi-shared-memory/shm_win_2d.jl) | Two-dimensional MPI shared-memory windows. |

## Dynamic Worker Management

| Example | Description |
|:--------|:------------|
| [`worker-management/query.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/worker-management/query.jl) | Runtime queries: MPI processes, worker threads, and their IDs. |
| [`worker-management/launch.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/worker-management/launch.jl) | Launching MPI processes at runtime with `add_worker`. |
| [`worker-management/launch_remove.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/worker-management/launch_remove.jl) | Adding and removing MPI processes at runtime. |

## Applications

| Example | Description |
|:--------|:------------|
| [`flux_measurement/pipeline.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/flux_measurement/pipeline.jl) | Detection of radio sources and measurement of their flux in FITS images. |
