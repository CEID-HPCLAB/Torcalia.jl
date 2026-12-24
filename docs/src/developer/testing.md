# Testing

`Torcalia` ships with an automated test suite in [`Torcalia/test`](https://github.com/CEID-HPCLAB/Torcalia.jl/tree/main/Torcalia/test). Because the runtime engine is initialized once per process and its behavior depends on the number of MPI processes and Julia threads, the test driver ([`runtests.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/Torcalia/test/runtests.jl)) launches each test suite as a separate MPI job (via the `mpiexec` provided by [MPI.jl](https://github.com/JuliaParallel/MPI.jl)) under several configurations:

| Suite | Coverage |
|:-----:|:--------:|
| [`aqua.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/Torcalia/test/suites/aqua.jl) | Code quality checks with [Aqua.jl](https://github.com/JuliaTesting/Aqua.jl): method ambiguities, type piracy, stale dependencies, compat bounds, undefined exports, persistent tasks |
| [`startup.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/Torcalia/test/suites/startup.jl) | Checks of the thread configuration and of the use of the API before the runtime is launched (e.g., rejection of interactive threads by `init`), and loading of the package without changing the logging of the application |
| [`failures.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/Torcalia/test/suites/failures.jl) | Failure handling: a failing manager thread, task, or main function aborts all MPI processes with a diagnostic instead of hanging, too few threads per MPI process are reported by `init`, and the tasks that the main function did not wait for are executed before shutdown |
| [`unit.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/Torcalia/test/suites/unit.jl) | Public API, configuration, thread-safe priority queue, lock-free and allocation-free polling of empty queues, work-stealing victim selection, matched receive and steal-half policy, scheduling-policy parsing, task assignment, timing statistics, logger (single process, runtime not launched) |
| [`tasks.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/Torcalia/test/suites/tasks.jl) | Task submission and synchronization, positional/keyword arguments, data dependencies (task DAGs), nested parallelism, callbacks, task priorities, task descriptor construction, release of completed tasks (memory) |
| [`skeletons.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/Torcalia/test/suites/skeletons.jl) | `map`, `starmap`, `reduce`, `mapReduce`, `filter`, `mapPairs`, `mapPairsReduce`, `scan`, `map_async`, `starmap_async` |
| [`distributed.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/Torcalia/test/suites/distributed.jl) | Task placement, scheduling policies (Round-Robin, Local, Random, WRR, user-defined), work stealing, task messages between MPI processes, SPMD execution, MPI interoperability, MPI shared-memory windows |
| [`workers.jl`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/Torcalia/test/suites/workers.jl) | Dynamic worker management: launching (`add_worker`) and removing (`remove_worker`) MPI processes at runtime |

To run the complete test suite, execute the following command from the repository root:
```bash
julia --project=Torcalia -e 'using Pkg; Pkg.test()'
```

By default, every runtime suite is executed with the `1x1`, `1x2`, `2x2`, `2x3`, and `3x2` configurations (`<MPI processes>x<threads per process>`), while `workers.jl` is executed only with the configurations that use more than one MPI process. The `aqua.jl`, `startup.jl`, and `failures.jl` suites are executed once, as single Julia processes without `mpiexec` (`failures.jl` launches its own MPI programs). The configurations, the suites, and the per-run timeout can be selected through environment variables, for example:
```bash
TORCALIA_TEST_CONFIGS="2x2,4x2" TORCALIA_TEST_SUITES="tasks,distributed" TORCALIA_TEST_TIMEOUT=600 julia --project=Torcalia -e 'using Pkg; Pkg.test()'
```

All examples can also be executed (each with the number of MPI processes and threads stated in its header) with:
```bash
julia --project=Torcalia examples/run_examples.jl [--max-procs N] [name filters...]
```

The test suite is continuously validated on the following platforms:

| Operating system | Julia | MPI implementation |
|:----------------:|:-----:|:------------------:|
| Linux (Ubuntu, x86-64) | 1.11, 1.12, 1.13, 1.14 (pre-release) | MPICH (via `MPICH_jll`) |
| macOS (Apple Silicon) | 1.11, 1.12, 1.13, 1.14 (pre-release) | MPICH (via `MPICH_jll`) |

The test suite runs automatically on GitHub Actions ([`CI.yml`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/.github/workflows/CI.yml)) for Julia `1.11`, `1.12`, and `1.13`, and for the `1.14` pre-release, on Linux and macOS on every push and pull request, and the code coverage is reported to [Codecov](https://app.codecov.io/gh/CEID-HPCLAB/Torcalia.jl). All examples are executed by the [`Examples.yml`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/.github/workflows/Examples.yml) workflow.
