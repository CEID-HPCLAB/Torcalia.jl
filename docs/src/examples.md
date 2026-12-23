# Examples

The following code snippets showcase key features and mechanisms of the `Torcalia` AMT runtime system, including work stealing, nested parallelism, and algorithmic skeletons. Additional examples, with detailed documentation, are available in the [`examples/`](https://github.com/CEID-HPCLAB/Torcalia.jl/tree/main/examples) directory.

The examples require `Torcalia` along with the packages listed in [`examples/Project.toml`](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/Project.toml). You can either add these packages to an existing Julia environment or use the environment provided in `examples/`. For the latter, launch the `Julia REPL` from the repository root and run:
```julia
julia> using Pkg
julia> Pkg.activate("./examples")
julia> Pkg.develop(path = "./Torcalia")
julia> Pkg.instantiate()
```

!!! note
    The `examples/` environment already declares the local `Torcalia` package via the `[sources]` section of its `Project.toml`. On Julia `version 1.11` or later, running `Pkg.activate("./examples")` followed by `Pkg.instantiate()` from the repository root is therefore sufficient. On earlier versions, `[sources]` is ignored, so also run `Pkg.develop(path = "./Torcalia")` after activating the environment.

!!! note
    In the following examples, `Torcalia` is imported as `Torc`, reflecting its origins in the [TORC](https://ieeexplore.ieee.org/document/6169554) runtime system.

!!! warning
    The `Torcalia` launch commands in the following examples assume Julia `version 1.12` or later. For earlier versions, adjust the command-line option for specifying the number of threads per MPI process (`-t` / `--threads`) accordingly.

## Submit and Wait

This example illustrates the *submit-wait* pattern in `Torcalia`. The main thread of the master process submits `n` tasks to compute the cubes of the integers from `1` to `n` and waits for all tasks to complete before retrieving and printing their results.

The example also demonstrates the `submit_wait` function, which submits an additional task and synchronously waits for its result.

```julia
import Torcalia as Torc

work(x::Int)::Int = x^3

function main()
  n = 10; data = 1:n

  tasks = [Torc.submit(work, x) for x in data]

  Torc.wait(tasks)

  for (i, task) in enumerate(tasks)
      result = Torc.result(task)

      println("Task $i: $(data[i])³ = $result")
  end

  result = Torc.submit_wait(work, n + 1)

  println("Task $(n + 1): $(n + 1)³ = $result")
end

Torc.init(main)
```

!!! note
    While waiting for the submitted tasks to complete, the main thread of the master process actively participates in executing tasks rather than remaining idle.

Example output when launching the `Torcalia` runtime with `4` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Task 1: 1³ = 1
Task 2: 2³ = 8
Task 3: 3³ = 27
Task 4: 4³ = 64
Task 5: 5³ = 125
Task 6: 6³ = 216
Task 7: 7³ = 343
Task 8: 8³ = 512
Task 9: 9³ = 729
Task 10: 10³ = 1000
Task 11: 11³ = 1331
Torcalia [node 0]: created = 11, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 3]: created = 0, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.101s, average execution time = 0.002s
```

## Task Arguments

`Torcalia` supports submitting tasks with positional and/or keyword arguments.

The following example demonstrates how to provide both types of arguments when submitting a task and how to retrieve them from the corresponding task descriptor.

!!! note
    The `input` and `kw_input` functions return the positional and keyword arguments, respectively, associated with a task descriptor.

```julia
import Torcalia as Torc

function add(a::Int, b::Int; c::Int = 0, d::Int = 0)::Int
  a + b + c + d
end

function main()
n = 4

tasks = Torc.Future[]

for i in 1:n
  pos_args = (i, 2 * i)
  kw_args = (; c = i + 5, d = i - 3)

  push!(tasks, Torc.submit(add, pos_args...; kw_args...))
end

Torc.wait(tasks)

for (idx, task) in enumerate(tasks)
  pos_args = Torc.input(task)
  kw_args = Torc.kw_input(task)

  result = Torc.result(task)

  pos_str = join(pos_args, ", ")
  kw_str = join(["$k = $v" for (k, v) in pairs(kw_args)], ", ")

  println("Task $idx: add($pos_str; $kw_str) = $result")
end

end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Task 1: add(1, 2; c = 6, d = -2) = 7
Task 2: add(2, 4; c = 7, d = -1) = 12
Task 3: add(3, 6; c = 8, d = 0) = 17
Task 4: add(4, 8; c = 9, d = 1) = 22
Torcalia [node 0]: created = 4, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.149s, average execution time = 0.005s
```

## Task Dependencies

As described in the [Software Architecture](architecture.md) section, task functions can accept *futures* (task descriptors) referring to the results of previously submitted tasks, thereby expressing *data dependencies*. The runtime system **automatically** detects these dependencies and **dynamically** schedules ready tasks across available processing units to exploit concurrency.

!!! tip
    To detect dependencies, `Torcalia` scans task arguments for *futures*. Arguments whose type cannot contain a future (e.g., arrays of numbers or of plain structs) are skipped at no cost, whereas containers with abstract element types (e.g., `Vector{Any}`) are scanned element by element. For large arguments, prefer concretely typed containers.

This code example showcases how data dependencies between tasks are expressed in `Torcalia`, enabling *dependency-aware* dynamic task scheduling. Task `C` depends on the results of tasks `A` and `B` and is therefore scheduled only after both complete, whereas task `D` depends only on task `A` and can start as soon as `A` completes. Tasks `A` and `B` can be executed concurrently, as can tasks `C` and `D`, since they are independent of each other.

```julia
import Torcalia as Torc

square(x::Int)::Int = x^2

double(x::Torc.Future)::Int = 2 * Torc.result(x)

function add(x::Torc.Future, y::Torc.Future)::Int
  Torc.result(x) + Torc.result(y)
end

"""
Task dependency DAG:

A = square(2) = 4            B = square(4) = 16
  │  │                            │
  │  │                            │
  │  └─────────────────────────┐  │
  │                            │  │
  ▼                            ▼  ▼
  D = double(A) = 8    C = add(A, B) = 20
"""

function main()
  taskA = Torc.submit(square, 2) # 4
  taskB = Torc.submit(square, 4) # 16

  taskC = Torc.submit(add, taskA, taskB) # 4 + 16 = 20
  taskD = Torc.submit(double, taskA) # 2 * 4 = 8

  Torc.wait([taskC, taskD])

  @assert Torc.result(taskC) == 20
  @assert Torc.result(taskD) == 8
end

Torc.init(main)
```

#### Nested Dependencies

`Torcalia` also supports nested task dependencies.

The following example demonstrates how nested task dependencies can be expressed in `Torcalia`. Task `B` depends on Task `A`, and task `D` depends on both tasks `B` and `C`. Internally, task `D` creates its own sub-DAG of tasks (`E`, `F`) that are executed in parallel (*nested parallelism*).

```julia
import Torcalia as Torc

function workA(x::Int)::Int
  println("Task A started → Input: $x.")

  sleep(2)

  result = 2 * x

  println("Task A completed → Result: $result.")

  result
end

function workB(x::Torc.Future)::Int
  x = Torc.result(x)

  println("Task B started → Input: Task A = $x.")

  sleep(1)

  result = 4 * x

  println("Task B completed → Result: $result.")

  result
end

function workC(x::Int)::Int
  println("Task C started → Input: $x.")

  sleep(1.5)

  result = x - 2

  println("Task C completed → Result: $result.")

  result
end

function workD(x::Torc.Future, y::Torc.Future)::Int
  x = Torc.result(x) # 40
  y = Torc.result(y) # 8

  println("Task D started → Inputs: Task B = $x, Task C = $y.")

  taskE = Torc.submit(workE, x) # 40 + 1 = 41
  taskF = Torc.submit(workF, y) # 8 * 3 = 24

  Torc.wait([taskE, taskF])

  result = 4 * Torc.result(taskE) + 2 * Torc.result(taskF) # 4 * 41 + 2 * 24 = 164 + 48 = 212

  println("Task D completed → Result: $result.")

  result
end

function workE(x::Int)::Int
  println("Task E started → Input: $x.")

  sleep(1.2)

  result = x + 1

  println("Task E completed → Result: $result.")

  result
end

function workF(y::Int)::Int
  println("Task F started → Input: $y.")

  sleep(0.5)

  result = y * 3

  println("Task F completed → Result: $result.")

  result
end

"""
Task dependency DAG:

A (2s) ──> B (1s) ──┐
                    ├──> D ──┬──> E (1.2s)
C (1.5s) ───────────┘        │
                             └──> F (0.5s)
"""

function main()
  x = 5; y = 10

  taskA = Torc.submit(workA, x) # 2 * 5 = 10
  taskB = Torc.submit(workB, taskA) # 4 * 10 = 40
  taskC = Torc.submit(workC, y) # 10 - 2 = 8
  taskD = Torc.submit(workD, taskB, taskC) # 212

  Torc.wait(taskD)

  @assert Torc.result(taskD) == 212
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Task A started → Input: 5.
Task C started → Input: 10.
Task A completed → Result: 10.
Task B started → Input: Task A = 10.
Task C completed → Result: 8.
Task B completed → Result: 40.
Task D started → Inputs: Task B = 40, Task C = 8.
Task E started → Input: 40.
Task F started → Input: 8.
Task F completed → Result: 24.
Task E completed → Result: 41.
Task D completed → Result: 212.
Torcalia [node 0]: created = 4, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 2, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 2
Torcalia [tasks]: average pending time = 0.962s, average execution time = 1.327s
```

## Task Prioritization

Priority-based task scheduling is supported through three priority levels: `high`, `medium`, and `low`. Tasks are scheduled according to their priority level, with higher-priority tasks taking precedence over lower-priority ones as worker threads become available.

!!! info "Important"
    Tasks default to `low` priority unless otherwise specified.

The following example submits `12` tasks, all executing the same task function, which takes approximately one second to complete. The tasks are submitted in ascending priority order: four with `low` priority, followed by four with `medium` priority and four with `high` priority.

```julia
import Torcalia as Torc

function work(i::Int, p::Torc.TaskPriorityLevel)
  sleep(1)

  println("Node $(Torc.node_id()): Task $i finished (priority = $(p.level)).")
end

function main()
  println("Submitting 12 tasks: 4 low, 4 medium, 4 high priority.")

  priorities = vcat(
      fill(Torc.TaskPriority.low, 4),
      fill(Torc.TaskPriority.medium, 4),
      fill(Torc.TaskPriority.high, 4)
  )

  tasks = Torc.Future[]

  for (i, p) in enumerate(priorities)
      push!(tasks, Torc.submit(work, i, p; priority = p))
  end

  Torc.wait(tasks)
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
Submitting 12 tasks: 4 low, 4 medium, 4 high priority.
Node 1: Task 2 finished (priority = low).
Node 0: Task 9 finished (priority = high).
Node 1: Task 10 finished (priority = high).
Node 0: Task 11 finished (priority = high).
Node 1: Task 12 finished (priority = high).
Node 0: Task 5 finished (priority = medium).
Node 1: Task 6 finished (priority = medium).
Node 0: Task 7 finished (priority = medium).
Node 1: Task 8 finished (priority = medium).
Node 0: Task 1 finished (priority = low).
Node 1: Task 4 finished (priority = low).
Node 0: Task 3 finished (priority = low).
Torcalia [node 0]: created = 12, executed = 6, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 6, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 2.681s, average execution time = 1.006s
```

!!! note
    Tasks are submitted in ascending priority order (`low`, `medium`, then `high`) and distributed cyclically across the two MPI processes: odd-numbered tasks are assigned to rank 0, while even-numbered tasks are assigned to rank 1.

    Note that the first task to finish (`Task 2`) has low priority. This is due to the different execution states of the two worker threads.

    The master worker (the worker thread on `MPI rank 0`) submits all tasks before entering its dispatch loop through `Torcalia.wait(tasks)`. By that point, all tasks assigned to its local workpile are available, allowing it to execute them in priority order: `high`, `medium`, then `low`.

    In contrast, the worker on `MPI rank 1` is already idle in its dispatch loop, waiting for incoming tasks. When task `2` arrives, it starts executing immediately, since no higher-priority task are yet available in its local workpile. While task 2 is running, the master worker continues submitting the remaining tasks assigned to `MPI rank 1` (`4`, `6`, `8`, `10` and `12`). By the time task `2` finishes, these tasks are available in the local workpile of `MPI rank 1`, allowing the worker to execute them in priority order: `high`, `medium`, then `low`.

!!! info "Important"
    By default, the `Torcalia` runtime employs a *round-robin* task scheduling policy.

## Task Pinning

In the `Torcalia` runtime, tasks can be pinned to specific MPI processes to control where they execute. This is useful when data locality or resource affinity is important.

Task pinning is configured by setting the `node` argument in the `submit` call to the MPI rank of the process on which the task should execute.

!!! info "Important"
    When work stealing is enabled, pinned tasks can still be stolen by idle nodes unless `forced_node = true` is set. This ensures that tasks execute exclusively on their assigned node.

The following example illustrates three scenarios, with all tasks submitted to `node 0`:

- `Case 1`: Pinned to `node 0`, work stealing disabled: All tasks remain on `node 0`, while the other nodes remain idle.

- `Case 2`: Pinned to `node 0`, work stealing enabled: Idle nodes can steal pending tasks from `node 0`.

- `Case 3`: Pinned to `node 0`, work stealing enabled, `forced_node = true`: All tasks execute exclusively on `node 0`, even when work stealing is enabled.

!!! note
    This example assumes that each cluster node runs a single MPI process. Therefore, the terms MPI process and node are used interchangeably.

```julia
import Torcalia as Torc

function work(x::Int)::Int
  sleep(0.2)

  y = x * x

  println("Node $(Torc.node_id()) (worker thread $(Torc.worker_local_id())): work (input = $x, output = $y)")

  y
end

function main()
  ntasks = 4

  println("\nCase 1: Pinned to node 0, work stealing disabled (default).")

  tasks = [Torc.submit(work, i; node = 0) for i in 1:ntasks]
  Torc.wait(tasks)

  Torc.enable_stealing() # Enables the inter-node work stealing mechanism
  println("\nCase 2: Pinned to node 0, work stealing enabled and forced_node = false (tasks can be stolen).")

  tasks = [Torc.submit(work, i; node = 0) for i in 1:ntasks]
  Torc.wait(tasks)

  println("\nCase 3: Pinned to node 0, work stealing enabled and forced_node = true (tasks cannot be stolen).")

  tasks = [Torc.submit(work, i; node = 0, forced_node = true) for i in 1:ntasks]
  Torc.wait(tasks)
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts

Case 1: Pinned to node 0, work stealing disabled (default).
Node 0 (worker thread 1): work (input = 1, output = 1)
Node 0 (worker thread 1): work (input = 2, output = 4)
Node 0 (worker thread 1): work (input = 3, output = 9)
Node 0 (worker thread 1): work (input = 4, output = 16)

Case 2: Pinned to node 0, work stealing enabled and forced_node = false (tasks can be stolen).
Node 0 (worker thread 1): work (input = 1, output = 1)
Node 1 (worker thread 1): work (input = 4, output = 16)
Node 2 (worker thread 1): work (input = 3, output = 9)
Node 3 (worker thread 1): work (input = 2, output = 4)

Case 3: Pinned to node 0, work stealing enabled and forced_node = true (tasks cannot be stolen).
Node 0 (worker thread 1): work (input = 1, output = 1)
Node 0 (worker thread 1): work (input = 2, output = 4)
Node 0 (worker thread 1): work (input = 3, output = 9)
Node 0 (worker thread 1): work (input = 4, output = 16)
Torcalia [node 0]: created = 12, executed = 9, stole = 0, stolen = 3, steal_attempts = 4, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 1, stole = 1, stolen = 0, steal_attempts = 14, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 1, stole = 1, stolen = 0, steal_attempts = 14, max_queue_depth = 0
Torcalia [node 3]: created = 0, executed = 1, stole = 1, stolen = 0, steal_attempts = 14, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.270s, average execution time = 0.154s
```

## Task Scheduling Policies

In the current release (`v0.3.0`), `Torcalia` supports **four** task scheduling policies:

- **Round-Robin (default)**: Tasks are distributed across MPI processes in a cyclic manner. For example, with `8` tasks and `2` MPI processes, each running `2` worker threads, tasks `1`, `2`, `5`, and `6` are assigned to `MPI rank 0`, while tasks `3`, `4`, `7`, and `8` are assigned to `MPI rank 1`.

- **Weighted Round-Robin**: Tasks are distributed across MPI processes according to user-defined weights. This policy is particularly useful in heterogeneous computing environments. For example, with `8` tasks and `3` MPI processes, each running `2` worker threads, and weights of `1`, `1`, and `2` for `MPI ranks 0`, `1`, and `2`, respectively, tasks `1` and `5` are assigned to `MPI rank 0`, tasks `2` and `6` to `MPI rank 1`, and tasks `3`, `4`, `7`, and `8` to `MPI rank 2`.

- **Local**: Each task is assigned to the MPI process that submitted it.

- **Random**: Each task is assigned to a randomly selected MPI process.

!!! tip
    The task scheduling policy used by `Torcalia` can be configured either through the `TORCALIA_DISTRIBUTION_POLICY` environment variable (see [Environment Variables](api.md#Environment-Variables)) or at runtime by calling `Torcalia.set_scheduling_policy` (see [Runtime Engine Query and Configuration](api.md#Runtime-Engine-Query-and-Configuration)).

User-defined policies are also supported, allowing application-specific knowledge to be incorporated into runtime scheduling decisions. These policies can be provided as callable functions (`Function`) through the `distribution_policy` argument of `Torcalia.submit`. Each function must return the MPI rank to which the task being submitted will be assigned. These functions may also accept optional positional arguments.

!!! note
    If the user-provided scheduling function returns an invalid MPI rank, the task is assigned according to the *round-robin* policy.

The following example launches `Torcalia` with `4` MPI processes, each running `1` worker thread, and demonstrates how `20` submitted tasks are distributed across the processes according to the selected scheduling policy.

- **Round-Robin**: Tasks `1`, `5`, `9`, `13`, and `17` are assigned to `MPI rank 0`; Tasks `2`, `6`, `10`, `14`, and `18` to `MPI rank 1`; Tasks `3`, `7`, `11`, `15`, and `19` to `MPI rank 2`; and Tasks `4`, `8`, `12`, `16`, and `20` to `MPI rank 3`.

- **Weighted Round-Robin (WRR)**: With weights `[1, 6, 2, 1]` assigned to `MPI ranks 0`, `1`, `2`, and `3`, respectively, tasks are distributed as follows: tasks `1` and `11` are assigned to `MPI rank 0`; tasks `2–7` and `12–17` to `MPI rank 1`; tasks `8`, `9`, `18`, and `19` to `MPI rank 2`; and tasks `10` and `20` to `MPI rank 3`.

- **Local**: All tasks remain on `MPI rank 0`, which submits them. Since work stealing is disabled, worker threads on the other MPI processes cannot steal these tasks.

- **Random**: Tasks are assigned to MPI processes randomly.

- **Custom scheduling policy:** The user-defined scheduling function (`custom_scheduling_policy`) distributes tasks across `4` MPI processes based on their indices, assigning even-indexed tasks alternately to `MPI ranks 0` and `1`, and odd-indexed tasks alternately to `MPI ranks 2` and `3`. The resulting distribution is as follows:

  |      Even-indexed tasks             |       Odd-indexed tasks             |
  |:-----------------------------------:|:-----------------------------------:|
  | `MPI rank 0` → `[2, 6, 10, 14, 18]` | `MPI rank 2` → `[1, 5, 9, 13, 17]`  |
  | `MPI rank 1` → `[4, 8, 12, 16, 20]` | `MPI rank 3` → `[3, 7, 11, 15, 19]` |

```julia
import Torcalia as Torc

function work(x::Int)::Int
  node_id = Torc.node_id()

  local_worker_id = Torc.worker_local_id()

  sleep(0.5)

  y = x^2

  println("[MPI Rank: $node_id, Worker thread local ID: $local_worker_id, Task: $x] Work: input = $x, output = $y.")

  y
end

function custom_scheduling_policy(task_id::Int)::Int
  if iseven(task_id)
      return mod(task_id ÷ 2 - 1, 2)
  end

  2 + mod((task_id - 1) ÷ 2, 2)
end

"""
Round-Robin:
┌──────────┬────────────────────┬───────┬──────┐
│ MPI rank │       Tasks        │ Count │  %   │
├──────────┼────────────────────┼───────┼──────┤
│    0     │ [1, 5, 9, 13, 17]  │   5   │ 25%  │
│    1     │ [2, 6, 10, 14, 18] │   5   │ 25%  │
│    2     │ [3, 7, 11, 15, 19] │   5   │ 25%  │
│    3     │ [4, 8, 12, 16, 20] │   5   │ 25%  │
└──────────┴────────────────────┴───────┴──────┘

Weighted Round-Robin (WRR):
┌──────────┬──────────────────────────┬───────┬──────┐
│ MPI rank │           Tasks          │ Count │  %   │
├──────────┼──────────────────────────┼───────┼──────┤
│    0     │ [1, 11]                  │   2   │ 10%  │
│    1     │ [2, 3, 4, 5, 6, 7,       │       │      │
│          │  12, 13, 14, 15, 16, 17] │  12   │ 60%  │
│    2     │ [8, 9, 18, 19]           │   4   │ 20%  │
│    3     │ [10, 20]                 │   2   │ 10%  │
└──────────┴──────────────────────────┴───────┴──────┘

Local:
┌──────────┬──────────────────────────────────────┬───────┬──────┐
│ MPI rank │                 Tasks                │ Count │  %   │
├──────────┼──────────────────────────────────────┼───────┼──────┤
│    0     │ [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,  │  20   │ 100% │
│          │  12, 13, 14, 15, 16, 17, 18, 19, 20] │       │      │
│    1     │ []                                   │   0   │  0%  │
│    2     │ []                                   │   0   │  0%  │
│    3     │ []                                   │   0   │  0%  │
└──────────┴──────────────────────────────────────┴───────┴──────┘

Custom Scheduling Policy:
┌──────────┬────────────────────┬───────┬──────┐
│ MPI rank │        Tasks       │ Count │  %   │
├──────────┼────────────────────┼───────┼──────┤
│    0     │ [2, 6, 10, 14, 18] │   5   │ 25%  │
│    1     │ [4, 8, 12, 16, 20] │   5   │ 25%  │
│    2     │ [1, 5, 9, 13, 17]  │   5   │ 25%  │
│    3     │ [3, 7, 11, 15, 19] │   5   │ 25%  │
└──────────┴────────────────────┴───────┴──────┘
"""

function main()
  ntasks = 20

  inputs = 1:ntasks

  println("Submitting $ntasks tasks. Scheduling policy: $(Torc.get_scheduling_policy()).")

  tasks = [Torc.submit(work, x) for x in inputs]

  Torc.wait(tasks)

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))

  weights = [1, 6, 2, 1]

  Torc.set_scheduling_policy(:WRR, weights)

  println("\nSubmitting $ntasks tasks. Scheduling policy: \
            $(Torc.get_scheduling_policy()) with weights $weights.")

  tasks = [Torc.submit(work, x) for x in inputs]

  Torc.wait(tasks)

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))

  Torc.set_scheduling_policy(:LOCAL)

  println("\nSubmitting $ntasks tasks. Scheduling policy: $(Torc.get_scheduling_policy()).")

  tasks = [Torc.submit(work, x) for x in inputs]

  Torc.wait(tasks)

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))

  Torc.set_scheduling_policy(:RANDOM)

  println("\nSubmitting $ntasks tasks. Scheduling policy: $(Torc.get_scheduling_policy()).")

  tasks = [Torc.submit(work, x) for x in inputs]

  Torc.wait(tasks)

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))

  println("\nSubmitting $ntasks tasks with custom scheduling policy.")

  tasks = [Torc.submit(work, x; distribution_policy = (custom_scheduling_policy, x)) for x in inputs]

  Torc.wait(tasks)

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
Submitting 20 tasks. Scheduling policy: ROUND_ROBIN.
[MPI Rank: 0, Worker thread local ID: 1, Task: 1] Work: input = 1, output = 1.
[MPI Rank: 3, Worker thread local ID: 1, Task: 4] Work: input = 4, output = 16.
[MPI Rank: 2, Worker thread local ID: 1, Task: 3] Work: input = 3, output = 9.
[MPI Rank: 1, Worker thread local ID: 1, Task: 2] Work: input = 2, output = 4.
[MPI Rank: 0, Worker thread local ID: 1, Task: 5] Work: input = 5, output = 25.
[MPI Rank: 3, Worker thread local ID: 1, Task: 8] Work: input = 8, output = 64.
[MPI Rank: 2, Worker thread local ID: 1, Task: 7] Work: input = 7, output = 49.
[MPI Rank: 1, Worker thread local ID: 1, Task: 6] Work: input = 6, output = 36.
[MPI Rank: 0, Worker thread local ID: 1, Task: 9] Work: input = 9, output = 81.
[MPI Rank: 3, Worker thread local ID: 1, Task: 12] Work: input = 12, output = 144.
[MPI Rank: 2, Worker thread local ID: 1, Task: 11] Work: input = 11, output = 121.
[MPI Rank: 1, Worker thread local ID: 1, Task: 10] Work: input = 10, output = 100.
[MPI Rank: 0, Worker thread local ID: 1, Task: 13] Work: input = 13, output = 169.
[MPI Rank: 3, Worker thread local ID: 1, Task: 16] Work: input = 16, output = 256.
[MPI Rank: 2, Worker thread local ID: 1, Task: 15] Work: input = 15, output = 225.
[MPI Rank: 1, Worker thread local ID: 1, Task: 14] Work: input = 14, output = 196.
[MPI Rank: 0, Worker thread local ID: 1, Task: 17] Work: input = 17, output = 289.
[MPI Rank: 3, Worker thread local ID: 1, Task: 20] Work: input = 20, output = 400.
[MPI Rank: 2, Worker thread local ID: 1, Task: 19] Work: input = 19, output = 361.
[MPI Rank: 1, Worker thread local ID: 1, Task: 18] Work: input = 18, output = 324.

Submitting 20 tasks. Scheduling policy: WRR with weights [1, 6, 2, 1].
[MPI Rank: 0, Worker thread local ID: 1, Task: 1] Work: input = 1, output = 1.
[MPI Rank: 1, Worker thread local ID: 1, Task: 2] Work: input = 2, output = 4.
[MPI Rank: 3, Worker thread local ID: 1, Task: 10] Work: input = 10, output = 100.
[MPI Rank: 2, Worker thread local ID: 1, Task: 8] Work: input = 8, output = 64.
[MPI Rank: 0, Worker thread local ID: 1, Task: 11] Work: input = 11, output = 121.
[MPI Rank: 1, Worker thread local ID: 1, Task: 3] Work: input = 3, output = 9.
[MPI Rank: 2, Worker thread local ID: 1, Task: 9] Work: input = 9, output = 81.
[MPI Rank: 3, Worker thread local ID: 1, Task: 20] Work: input = 20, output = 400.
[MPI Rank: 1, Worker thread local ID: 1, Task: 4] Work: input = 4, output = 16.
[MPI Rank: 2, Worker thread local ID: 1, Task: 18] Work: input = 18, output = 324.
[MPI Rank: 1, Worker thread local ID: 1, Task: 5] Work: input = 5, output = 25.
[MPI Rank: 2, Worker thread local ID: 1, Task: 19] Work: input = 19, output = 361.
[MPI Rank: 1, Worker thread local ID: 1, Task: 6] Work: input = 6, output = 36.
[MPI Rank: 1, Worker thread local ID: 1, Task: 7] Work: input = 7, output = 49.
[MPI Rank: 1, Worker thread local ID: 1, Task: 12] Work: input = 12, output = 144.
[MPI Rank: 1, Worker thread local ID: 1, Task: 13] Work: input = 13, output = 169.
[MPI Rank: 1, Worker thread local ID: 1, Task: 14] Work: input = 14, output = 196.
[MPI Rank: 1, Worker thread local ID: 1, Task: 15] Work: input = 15, output = 225.
[MPI Rank: 1, Worker thread local ID: 1, Task: 16] Work: input = 16, output = 256.
[MPI Rank: 1, Worker thread local ID: 1, Task: 17] Work: input = 17, output = 289.

Submitting 20 tasks. Scheduling policy: LOCAL.
[MPI Rank: 0, Worker thread local ID: 1, Task: 1] Work: input = 1, output = 1.
[MPI Rank: 0, Worker thread local ID: 1, Task: 2] Work: input = 2, output = 4.
[MPI Rank: 0, Worker thread local ID: 1, Task: 3] Work: input = 3, output = 9.
[MPI Rank: 0, Worker thread local ID: 1, Task: 4] Work: input = 4, output = 16.
[MPI Rank: 0, Worker thread local ID: 1, Task: 5] Work: input = 5, output = 25.
[MPI Rank: 0, Worker thread local ID: 1, Task: 6] Work: input = 6, output = 36.
[MPI Rank: 0, Worker thread local ID: 1, Task: 7] Work: input = 7, output = 49.
[MPI Rank: 0, Worker thread local ID: 1, Task: 8] Work: input = 8, output = 64.
[MPI Rank: 0, Worker thread local ID: 1, Task: 9] Work: input = 9, output = 81.
[MPI Rank: 0, Worker thread local ID: 1, Task: 10] Work: input = 10, output = 100.
[MPI Rank: 0, Worker thread local ID: 1, Task: 11] Work: input = 11, output = 121.
[MPI Rank: 0, Worker thread local ID: 1, Task: 12] Work: input = 12, output = 144.
[MPI Rank: 0, Worker thread local ID: 1, Task: 13] Work: input = 13, output = 169.
[MPI Rank: 0, Worker thread local ID: 1, Task: 14] Work: input = 14, output = 196.
[MPI Rank: 0, Worker thread local ID: 1, Task: 15] Work: input = 15, output = 225.
[MPI Rank: 0, Worker thread local ID: 1, Task: 16] Work: input = 16, output = 256.
[MPI Rank: 0, Worker thread local ID: 1, Task: 17] Work: input = 17, output = 289.
[MPI Rank: 0, Worker thread local ID: 1, Task: 18] Work: input = 18, output = 324.
[MPI Rank: 0, Worker thread local ID: 1, Task: 19] Work: input = 19, output = 361.
[MPI Rank: 0, Worker thread local ID: 1, Task: 20] Work: input = 20, output = 400.

Submitting 20 tasks. Scheduling policy: RANDOM.
[MPI Rank: 0, Worker thread local ID: 1, Task: 2] Work: input = 2, output = 4.
[MPI Rank: 2, Worker thread local ID: 1, Task: 3] Work: input = 3, output = 9.
[MPI Rank: 1, Worker thread local ID: 1, Task: 1] Work: input = 1, output = 1.
[MPI Rank: 3, Worker thread local ID: 1, Task: 12] Work: input = 12, output = 144.
[MPI Rank: 0, Worker thread local ID: 1, Task: 6] Work: input = 6, output = 36.
[MPI Rank: 2, Worker thread local ID: 1, Task: 4] Work: input = 4, output = 16.
[MPI Rank: 1, Worker thread local ID: 1, Task: 7] Work: input = 7, output = 49.
[MPI Rank: 3, Worker thread local ID: 1, Task: 17] Work: input = 17, output = 289.
[MPI Rank: 0, Worker thread local ID: 1, Task: 11] Work: input = 11, output = 121.
[MPI Rank: 2, Worker thread local ID: 1, Task: 5] Work: input = 5, output = 25.
[MPI Rank: 1, Worker thread local ID: 1, Task: 18] Work: input = 18, output = 324.
[MPI Rank: 0, Worker thread local ID: 1, Task: 19] Work: input = 19, output = 361.
[MPI Rank: 2, Worker thread local ID: 1, Task: 8] Work: input = 8, output = 64.
[MPI Rank: 2, Worker thread local ID: 1, Task: 9] Work: input = 9, output = 81.
[MPI Rank: 2, Worker thread local ID: 1, Task: 10] Work: input = 10, output = 100.
[MPI Rank: 2, Worker thread local ID: 1, Task: 13] Work: input = 13, output = 169.
[MPI Rank: 2, Worker thread local ID: 1, Task: 14] Work: input = 14, output = 196.
[MPI Rank: 2, Worker thread local ID: 1, Task: 15] Work: input = 15, output = 225.
[MPI Rank: 2, Worker thread local ID: 1, Task: 16] Work: input = 16, output = 256.
[MPI Rank: 2, Worker thread local ID: 1, Task: 20] Work: input = 20, output = 400.

Submitting 20 tasks with custom scheduling policy.
[MPI Rank: 0, Worker thread local ID: 1, Task: 2] Work: input = 2, output = 4.
[MPI Rank: 2, Worker thread local ID: 1, Task: 1] Work: input = 1, output = 1.
[MPI Rank: 1, Worker thread local ID: 1, Task: 4] Work: input = 4, output = 16.
[MPI Rank: 3, Worker thread local ID: 1, Task: 3] Work: input = 3, output = 9.
[MPI Rank: 0, Worker thread local ID: 1, Task: 6] Work: input = 6, output = 36.
[MPI Rank: 2, Worker thread local ID: 1, Task: 5] Work: input = 5, output = 25.
[MPI Rank: 1, Worker thread local ID: 1, Task: 8] Work: input = 8, output = 64.
[MPI Rank: 3, Worker thread local ID: 1, Task: 7] Work: input = 7, output = 49.
[MPI Rank: 0, Worker thread local ID: 1, Task: 10] Work: input = 10, output = 100.
[MPI Rank: 2, Worker thread local ID: 1, Task: 9] Work: input = 9, output = 81.
[MPI Rank: 1, Worker thread local ID: 1, Task: 12] Work: input = 12, output = 144.
[MPI Rank: 3, Worker thread local ID: 1, Task: 11] Work: input = 11, output = 121.
[MPI Rank: 0, Worker thread local ID: 1, Task: 14] Work: input = 14, output = 196.
[MPI Rank: 2, Worker thread local ID: 1, Task: 13] Work: input = 13, output = 169.
[MPI Rank: 1, Worker thread local ID: 1, Task: 16] Work: input = 16, output = 256.
[MPI Rank: 3, Worker thread local ID: 1, Task: 15] Work: input = 15, output = 225.
[MPI Rank: 0, Worker thread local ID: 1, Task: 18] Work: input = 18, output = 324.
[MPI Rank: 2, Worker thread local ID: 1, Task: 17] Work: input = 17, output = 289.
[MPI Rank: 1, Worker thread local ID: 1, Task: 20] Work: input = 20, output = 400.
[MPI Rank: 3, Worker thread local ID: 1, Task: 19] Work: input = 19, output = 361.
Torcalia [node 0]: created = 100, executed = 36, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 3]: created = 0, executed = 14, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 1]: created = 0, executed = 25, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 25, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 1.891s, average execution time = 0.449s
```

## Worker Management

This example demonstrates dynamic process management in `Torcalia` by adding and removing MPI processes at runtime.

The master process initially submits `16` tasks that compute the squares of the integers from `1` to `16`. It then adds two MPI processes and executes the same set of tasks again. Next, it removes one MPI process and re-executes the tasks to demonstrate the effect of process removal on execution time. In each case, the wall-clock time required to complete the submitted set of tasks is printed.

!!! warning
    The initial processes of the MPI communicator cannot be removed.

!!! info "Important"
    This example assumes that `Torcalia` is launched with 2 MPI processes.

!!! note
    Each task introduces an artificial delay of `2` seconds to illustrate the impact of adding and removing MPI processes on overall execution time.

```julia
import Torcalia as Torc

function work(x::Int)::Int
  sleep(2)

  y = x^2

  println("Work: input = $x, output = $y \
            on worker thread $(Torc.worker_local_id()) of node $(Torc.node_id()).")
  y
end

function main()
  ntasks = 16

  inputs = 1:ntasks

  t0 = Torc.gettime()

  tasks = [Torc.submit(work, x) for x in inputs]

  Torc.wait(tasks)

  elapsed = Torc.gettime()- t0

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))

  println("\nTotal elapsed time: $(round(elapsed, digits = 3)) seconds with $(Torc.num_nodes()) MPI processes \
              and $(Torc.num_local_workers()) Julia worker threads per process.")

  num_new_procs = 2

  Torc.add_worker(; num_procs = num_new_procs)

  println("\nAdded $num_new_procs new MPI processes. Total MPI processes: $(Torc.num_nodes()).")

  t0 = Torc.gettime()

  tasks = [Torc.submit(work, x) for x in inputs]

  Torc.wait(tasks)

  elapsed = Torc.gettime()- t0

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))

  println("\nTotal elapsed time: $(round(elapsed, digits = 3)) seconds with $(Torc.num_nodes()) MPI processes \
              and $(Torc.num_local_workers()) Julia worker threads per process.")

  remove_node_rank = 3

  Torc.remove_worker(; node_id = remove_node_rank)

  println("\nRemoved MPI process with rank: $remove_node_rank. Total MPI processes: $(Torc.num_nodes()).")

  t0 = Torc.gettime()

  tasks = [Torc.submit(work, x) for x in inputs]

  Torc.wait(tasks)

  elapsed = Torc.gettime()- t0

  @assert all(Torc.result(task) == inputs[i]^2 for (i, task) in enumerate(tasks))

  println("\nTotal elapsed time: $(round(elapsed, digits = 3)) seconds with $(Torc.num_nodes()) MPI processes \
              and $(Torc.num_local_workers()) Julia worker threads per process.")
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Work: input = 1, output = 1 on worker thread 2 of node 0.
Work: input = 2, output = 4 on worker thread 1 of node 0.
Work: input = 3, output = 9 on worker thread 2 of node 1.
Work: input = 4, output = 16 on worker thread 1 of node 1.
Work: input = 5, output = 25 on worker thread 2 of node 0.
Work: input = 6, output = 36 on worker thread 1 of node 0.
Work: input = 7, output = 49 on worker thread 1 of node 1.
Work: input = 8, output = 64 on worker thread 2 of node 1.
Work: input = 9, output = 81 on worker thread 2 of node 0.
Work: input = 10, output = 100 on worker thread 1 of node 0.
Work: input = 11, output = 121 on worker thread 1 of node 1.
Work: input = 12, output = 144 on worker thread 2 of node 1.
Work: input = 13, output = 169 on worker thread 2 of node 0.
Work: input = 14, output = 196 on worker thread 1 of node 0.
Work: input = 16, output = 256 on worker thread 2 of node 1.
Work: input = 15, output = 225 on worker thread 1 of node 1.

Total elapsed time: 8.491 seconds with 2 MPI processes and 2 Julia worker threads per process.

Added 2 new MPI processes. Total MPI processes: 4.
Work: input = 1, output = 1 on worker thread 2 of node 0.
Work: input = 3, output = 9 on worker thread 1 of node 1.
Work: input = 4, output = 16 on worker thread 2 of node 1.
Work: input = 5, output = 25 on worker thread 2 of node 2.
Work: input = 7, output = 49 on worker thread 2 of node 3.
Work: input = 8, output = 64 on worker thread 1 of node 3.
Work: input = 2, output = 4 on worker thread 1 of node 0.
Work: input = 6, output = 36 on worker thread 1 of node 2.
Work: input = 9, output = 81 on worker thread 2 of node 0.
Work: input = 11, output = 121 on worker thread 1 of node 1.
Work: input = 12, output = 144 on worker thread 2 of node 1.
Work: input = 13, output = 169 on worker thread 2 of node 2.
Work: input = 15, output = 225 on worker thread 2 of node 3.
Work: input = 16, output = 256 on worker thread 1 of node 3.
Work: input = 10, output = 100 on worker thread 1 of node 0.
Work: input = 14, output = 196 on worker thread 1 of node 2.

Total elapsed time: 4.648 seconds with 4 MPI processes and 2 Julia worker threads per process.

Torcalia: [node 3]: created = 0, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
2026-10-28 15:37:14.493 [runtime.logger INFO] MPI node 3 shut down successfully

Removed MPI process with rank: 3. Total MPI processes: 3.
Work: input = 5, output = 25 on worker thread 2 of node 0.
Work: input = 3, output = 9 on worker thread 2 of node 2.
Work: input = 1, output = 1 on worker thread 1 of node 1.
Work: input = 4, output = 16 on worker thread 1 of node 2.
Work: input = 6, output = 36 on worker thread 1 of node 0.
Work: input = 2, output = 4 on worker thread 2 of node 1.
Work: input = 11, output = 121 on worker thread 2 of node 0.
Work: input = 9, output = 81 on worker thread 2 of node 2.
Work: input = 7, output = 49 on worker thread 1 of node 1.
Work: input = 10, output = 100 on worker thread 1 of node 2.
Work: input = 12, output = 144 on worker thread 1 of node 0.
Work: input = 8, output = 64 on worker thread 2 of node 1.
Work: input = 15, output = 225 on worker thread 2 of node 2.
Work: input = 16, output = 256 on worker thread 1 of node 2.
Work: input = 13, output = 169 on worker thread 1 of node 1.
Work: input = 14, output = 196 on worker thread 2 of node 1.

Total elapsed time: 6.057 seconds with 3 MPI processes and 2 Julia worker threads per process.
Torcalia [node 0]: created = 48, executed = 16, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 18, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 10, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 1.770s, average execution time = 1.913s
```

## Callback Functions

After a task function completes, `Torcalia` can invoke a task callback either synchronously or asynchronously (default), depending on the value of the `async_callback` argument in `Torcalia.submit`. The callback receives the result returned by the corresponding task function as its argument.

In the following example, each task computes the square of an integer (`work`) and invokes a callback to display the result, depending on the task's ID. Tasks with even IDs invoke `cb_1`, while tasks with odd IDs invoke `cb_2`.

```julia
import Torcalia as Torc

function work(x::Int)::Int
  y = x^2

  local_thread_id = Torc.worker_local_id()
  println("Thread $local_thread_id on node $(Torc.node_id()): Work input = $x, output = $y")

  y
end

function cb_1(result::Int)
  local_thread_id = Torc.worker_local_id()
  println("Thread $local_thread_id on node $(Torc.node_id()): Callback 1 -> Result = $result")
end

function cb_2(result::Int)
  local_thread_id = Torc.worker_local_id()
  println("Thread $local_thread_id on node $(Torc.node_id()): Callback 2 -> Result = $result")
end

function main()
  ntasks = 4

  data = 1:ntasks

  tasks = [
      Torc.submit(work, x;
          callback = x % 2 == 0 ? cb_1 : cb_2,
          async_callback = false
      ) for x in data
  ]

  Torc.wait(tasks)

  for (idx, task) in enumerate(tasks)
      result = Torc.result(task)
      println("Task $idx: $(Torc.input(task)[1])² = $result.")
  end
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
Thread 1 on node 0: Work input = 1, output = 1
Thread 1 on node 0: Callback 2 -> Result = 1
Thread 1 on node 0: Work input = 3, output = 9
Thread 1 on node 0: Callback 2 -> Result = 9
Thread 1 on node 1: Work input = 2, output = 4
Thread 1 on node 1: Work input = 4, output = 16
Thread 2 on node 0: Callback 1 -> Result = 4
Thread 2 on node 0: Callback 1 -> Result = 16
Task 1: 1² = 1.
Task 2: 2² = 4.
Task 3: 3² = 9.
Task 4: 4² = 16.
Torcalia [node 0]: created = 8, executed = 6, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.179s, average execution time = 0.007s
```

!!! note
    By design, the manager thread of each MPI process is the thread with the highest ID. Since each process in this example is started with two threads, the manager thread has ID `2`.

    As the output shows, two callbacks are executed by the manager thread of `MPI rank 0`. This is the **only** case in which a manager thread executes user code. When a task is submitted on one rank but executed on another, its result is returned to the manager thread of the submitting rank. If the task has a synchronous callback (`async_callback = false`), the manager thread executes the callback immediately upon receiving the result. Since all tasks in this example are submitted on `rank 0`, the callbacks associated with the two tasks executed on `rank 1` are invoked by the manager thread of `rank 0`.

#### Reduction Operations

This example demonstrates the usage of callbacks in `Torcalia` to perform a reduction operation.

Each task computes the square of an integer and invokes a callback function (`cb`) that adds the result to a global variable (`total_sum`), thereby accumulating the partial results.

!!! info "Important"
    In `Torcalia`, callbacks are always assigned to workers on the MPI process that created the corresponding task. Since all tasks in this example are created by `MPI rank 0`, all callbacks are assigned to worker threads on `MPI rank 0`, allowing them to access the global `total_sum` variable directly. However, if work stealing is enabled, callback tasks may be stolen and executed on other MPI processes, where the global `total_sum` variable is not shared.

!!! note
    The global variable `total_sum` should be protected by a `ReentrantLock` to ensure thread-safe updates when multiple worker threads of the master process execute callbacks concurrently.

```julia
import Torcalia as Torc

function cb(result::Int)
  global total_sum

  lock(sum_lock) do
      total_sum += result
  end
end

function work(x::Int)::Int
  x^2
end

function main()
  global total_sum = 0
  global sum_lock = ReentrantLock()

  ntasks = 20

  data = 1:ntasks

  tasks = [Torc.submit(work, x; callback = cb, async_callback = false) for x in data]

  Torc.wait(tasks)

  @assert total_sum == Base.sum(x^2 for x in 1:ntasks)
end

Torc.init(main)
```

## Nested Parallelism

Each term of the Fibonacci sequence is defined as the sum of the two preceding terms and can thus be computed recursively. This example demonstrates the parallel recursive computation of the ``n``-th term using `Torcalia`.

Multiple levels of parallelism are exposed by recursively submitting two tasks within each task function and waiting for their results, forming a hierarchical dependency graph. To avoid task oversubscription, the depth of recursive task spawning is bounded.

!!! note
    Since this example is intended to show `Torcalia's` support for nested parallelism, identical function calls are recomputed rather than memoized.

```julia
import Torcalia as Torc

function fibonacci(n::Int)::Int
  n < 2 && return n
  n < 30 && return fibonacci(n - 1) + fibonacci(n - 2)

  taskA = Torc.submit(fibonacci, n - 1)
  taskB = Torc.submit(fibonacci, n - 2)

  Torc.wait([taskA, taskB])
  Torc.result(taskA) + Torc.result(taskB)
end

function main()
  N = 42

  t0 = Torc.gettime()

  value = fibonacci(N)

  elapsed = Torc.gettime() - t0

  @assert value == 267_914_296
end

Torc.init(main)
```

## Work Stealing

This example demonstrates how `Torcalia` uses *work stealing* to provide **adaptive load balancing**, achieving efficient resource utilization even for highly irregular workloads.

The master process spawns `16` tasks that compute the fourth powers of the integers from `1` to `16`. To simulate an imbalanced workload, tasks assigned to even-ranked MPI processes (`0`, `2`, `4`, ...) incur an artificial delay of `2` seconds, while those assigned to odd-ranked MPI processes (`1`, `3`, `5`, ...) execute without delay.

The example compares the following two scenarios:

- `Case 1`: Tasks are initially distributed according to the `round-robin` scheduling policy. When workers become idle, they can steal tasks from other MPI processes that still have work to do (**Work Stealing Enabled**).

- `Case 2`: Tasks are distributed according to the same `round-robin` policy, but, this time, the work stealing mechanism is disabled. As a result, tasks remain on their initially assigned MPI processes, even when some workers become idle while others are still busy (**Work Stealing Disabled**).

!!! info "Important"
    To demonstrate the impact of inter-node work stealing, launch `Torcalia` with **at least two** MPI processes and exactly **one** worker thread per process.

```julia
import Torcalia as Torc

function work(x::Int)::Int
  (x - 1) % 2 == 0 ? sleep(2) : nothing

  y = x^4

  println("Node $(Torc.node_id()) (worker thread \
          $(Torc.worker_local_id())): work (input = $x, output = $y)")

  y
end

function main()
  ntasks = 16

  Torc.enable_stealing()

  println("Case 1: Submitting $ntasks tasks with work stealing enabled.")

  t0 = Torc.gettime()

  tasks = [Torc.submit(work, i) for i in 1:ntasks]

  Torc.wait(tasks)

  elapsed = Torc.gettime() - t0

  println("Total elapsed time (Case 1): $(round(elapsed, digits = 3)) seconds.")

  @assert all(Torc.result(task) == (Torc.input(task)[1])^4 for task in tasks)

  Torc.disable_stealing()

  println("\nCase 2: Submitting $ntasks tasks with work stealing disabled.")

  t0 = Torc.gettime()

  tasks = [Torc.submit(work, i) for i in 1:ntasks]

  Torc.wait(tasks)

  elapsed = Torc.gettime() - t0

  println("Total elapsed time (Case 2): $(round(elapsed, digits = 3)) seconds.")

  @assert all(Torc.result(task) == (Torc.input(task)[1])^4 for task in tasks)
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
Case 1: Submitting 16 tasks with work stealing enabled.
Node 3 (worker thread 1): work (input = 8, output = 4096)
Node 3 (worker thread 1): work (input = 12, output = 20736)
Node 3 (worker thread 1): work (input = 16, output = 65536)
Node 1 (worker thread 1): work (input = 4, output = 256)
Node 1 (worker thread 1): work (input = 2, output = 16)
Node 1 (worker thread 1): work (input = 6, output = 1296)
Node 1 (worker thread 1): work (input = 10, output = 10000)
Node 1 (worker thread 1): work (input = 14, output = 38416)
Node 0 (worker thread 1): work (input = 1, output = 1)
Node 3 (worker thread 1): work (input = 5, output = 625)
Node 2 (worker thread 1): work (input = 3, output = 81)
Node 1 (worker thread 1): work (input = 9, output = 6561)
Node 0 (worker thread 1): work (input = 13, output = 28561)
Node 2 (worker thread 1): work (input = 7, output = 2401)
Node 1 (worker thread 1): work (input = 11, output = 14641)
Node 3 (worker thread 1): work (input = 15, output = 50625)
Total elapsed time (Case 1): 4.556 seconds.

Case 2: Submitting 16 tasks with work stealing disabled.
Node 3 (worker thread 1): work (input = 4, output = 256)
Node 3 (worker thread 1): work (input = 8, output = 4096)
Node 3 (worker thread 1): work (input = 12, output = 20736)
Node 3 (worker thread 1): work (input = 16, output = 65536)
Node 1 (worker thread 1): work (input = 2, output = 16)
Node 1 (worker thread 1): work (input = 6, output = 1296)
Node 1 (worker thread 1): work (input = 10, output = 10000)
Node 1 (worker thread 1): work (input = 14, output = 38416)
Node 0 (worker thread 1): work (input = 1, output = 1)
Node 2 (worker thread 1): work (input = 3, output = 81)
Node 0 (worker thread 1): work (input = 5, output = 625)
Node 2 (worker thread 1): work (input = 7, output = 2401)
Node 0 (worker thread 1): work (input = 9, output = 6561)
Node 2 (worker thread 1): work (input = 11, output = 14641)
Node 0 (worker thread 1): work (input = 13, output = 28561)
Node 2 (worker thread 1): work (input = 15, output = 50625)
Total elapsed time (Case 2): 8.059 seconds.
Torcalia [node 0]: created = 32, executed = 6, stole = 0, stolen = 2, steal_attempts = 4, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 11, stole = 3, stolen = 0, steal_attempts = 11, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 6, stole = 0, stolen = 2, steal_attempts = 9, max_queue_depth = 0
Torcalia [node 3]: created = 0, executed = 9, stole = 2, stolen = 1, steal_attempts = 11, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.901s, average execution time = 0.803s
```

## SPMD Execution Model

In addition to task-based execution, `Torcalia` supports `MPI's SPMD` programming model, allowing both paradigms to coexist within the same application.

This example demonstrates how the `Torcalia.spmd` function enables switching from task-based execution to SPMD execution within `Torcalia`. Each MPI process executes the same `work` function, operating on data determined by its MPI rank. Within `work`, `Torcalia.mapReduce` is used to process the data in parallel, illustrating how SPMD execution and task-based parallelism can be combined within a single application.

```julia
import Torcalia as Torc

function double(x::Int)::Int
  x * 2
end

function work(; multiplier::Int)::Tuple{Int, Int}
  node_id = Torc.node_id()
  num_nodes = Torc.num_nodes()

  A = fill(node_id, multiplier * num_nodes)

  result = Torc.mapReduce(double, +, A)

  result, node_id
end

function main()
  tasks = Torc.spmd(work; multiplier = 100)

  for (i, task) in enumerate(tasks)
      result = Torc.result(task)

      @assert result[1] == 2 * result[2] * 100 * Torc.num_nodes()
      println("MPI Process $(result[2]): sum(A) = $(result[1]).")
  end
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
MPI Process 3: sum(A) = 2400.
MPI Process 2: sum(A) = 1600.
MPI Process 1: sum(A) = 800.
MPI Process 0: sum(A) = 0.
Torcalia [node 0]: created = 20, executed = 17, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 2
Torcalia [node 1]: created = 16, executed = 17, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 2
Torcalia [node 3]: created = 16, executed = 17, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 2
Torcalia [node 2]: created = 16, executed = 17, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 2
Torcalia [tasks]: average pending time = 0.114s, average execution time = 0.136s
```

#### MPI Collective Operations

This example demonstrates how MPI collective operations can be used within `Torcalia` when the runtime switches to SPMD execution.

The master process (`MPI rank 0`) initializes an array `A`, which is broadcast to all MPI processes using `MPI.Bcast!`. Each process then scales its local copy by its MPI rank, and `MPI.Allreduce` computes the element-wise sum of the resulting arrays across all processes.

```julia
import Torcalia as Torc

using MPI

const N = 8
const A = zeros(Int, N)

function bcast_task()
  MPI.Bcast!(A, MPI.COMM_WORLD)
end

function local_computation()
  node_id = Torc.node_id()

  A .*= node_id

  println("Node $node_id (after local computation): A = $A.")
end

function reduce_task()
  node_id = Torc.node_id()

  result = MPI.Allreduce(A, +, MPI.COMM_WORLD)

  println("Node $node_id (after reduction): sum(A) = $result.")
end

function main()
  for i in 1:N
      A[i] = 100 * (i - 1)
  end

  Torc.spmd(bcast_task)
  Torc.spmd(local_computation)
  Torc.spmd(reduce_task)
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
Node 0 (after local computation): A = [0, 0, 0, 0, 0, 0, 0, 0].
Node 1 (after local computation): A = [0, 100, 200, 300, 400, 500, 600, 700].
Node 2 (after local computation): A = [0, 200, 400, 600, 800, 1000, 1200, 1400].
Node 3 (after local computation): A = [0, 300, 600, 900, 1200, 1500, 1800, 2100].
Node 0 (after reduction): sum(A) = [0, 600, 1200, 1800, 2400, 3000, 3600, 4200].
Node 2 (after reduction): sum(A) = [0, 600, 1200, 1800, 2400, 3000, 3600, 4200].
Node 3 (after reduction): sum(A) = [0, 600, 1200, 1800, 2400, 3000, 3600, 4200].
Node 1 (after reduction): sum(A) = [0, 600, 1200, 1800, 2400, 3000, 3600, 4200].
Torcalia [node 0]: created = 12, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 3]: created = 0, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 1]: created = 0, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.101s, average execution time = 0.027s
```

## MPI Interoperability

Although `Torcalia` is a high-level, AMT runtime system, it supports seamless interoperability with MPI, allowing developers to combine task-based parallelism with direct MPI operations.

This example demonstrates how MPI operations, including collective communication such as `MPI.gather` and `MPI.Allreduce`, can be performed in a `Torcalia` application, both before runtime initialization and from within `Torcalia` tasks.

!!! note
    The example also illustrates how multiple `Torcalia` runtime sessions can be initialized while keeping the MPI environment active by setting `MPI_finalize` to `false`.

```julia
import Torcalia as Torc

using MPI

rank = MPI.Comm_rank(MPI.COMM_WORLD)
size = MPI.Comm_size(MPI.COMM_WORLD)

function mpi_gather_outside()
  local_val = [rank + 1]
  all_vals = MPI.gather(local_val, MPI.COMM_WORLD)

  if rank == 0
      @assert vcat(all_vals...) == collect(1:size)
      println("Outside Torcalia (gather): $(vcat(all_vals...)).\n")
  end
end

function mpi_gather_inside()
  local_val = [rank + 1]
  all_vals = MPI.gather(local_val, MPI.COMM_WORLD)

  if rank == 0
      @assert vcat(all_vals...) == collect(1:size)
      println("Inside Torcalia (gather): $(vcat(all_vals...)).")
  end
end

function torcalia_gather()
  Torc.spmd(mpi_gather_inside)
end

function mpi_allreduce_outside()
  local_val = rank + 1
  total_sum = MPI.Allreduce(local_val, +, MPI.COMM_WORLD)

  if rank == 0
      @assert total_sum == sum(1:size)
      println("\nOutside Torcalia (Allreduce): $total_sum.\n")
  end
end

function mpi_allreduce_inside()
  local_val = rank + 1
  total_sum = MPI.Allreduce(local_val, +, MPI.COMM_WORLD)

  if rank == 0
      @assert total_sum == sum(1:size)
      println("Inside Torcalia (Allreduce): $total_sum.")
  end
end

function torcalia_allreduce()
  Torc.spmd(mpi_allreduce_inside)
end

mpi_gather_outside()

Torc.init(torcalia_gather; MPI_finalize = false)

mpi_allreduce_outside()

Torc.init(torcalia_allreduce)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Outside Torcalia (gather): [1, 2, 3, 4].

Torcalia: main starts
Inside Torcalia (gather): [1, 2, 3, 4].
Torcalia [node 0]: created = 4, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 2]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 3]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 1]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.157s, average execution time = 0.037s

Outside Torcalia (Allreduce): 10.

Torcalia: main starts
Inside Torcalia (Allreduce): 10.
Torcalia [node 2]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 3]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 1]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 0]: created = 4, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [tasks]: average pending time = 0.069s, average execution time = 0.021s
```

## MPI Shared-Memory Windows

This example demonstrates how *MPI shared-memory windows* can be used on top of `Torcalia`, enabling MPI processes within a shared memory island to directly map memory regions into a global shared address space.

A shared array `A` is allocated using `Torcalia.shw_alloc`, with one element per MPI process, and initialized by the master process. Each process then doubles the value of its corresponding element. Once all tasks have completed, the master process's main thread prints the updated array.

```julia
import Torcalia as Torc

function work(idx::Int; A::Vector{Int})
  old_value = A[idx]

  A[idx] = 2 * A[idx]

  new_value = A[idx]

  println("[MPI Rank: $(Torc.node_id())] Worker thread \
           $(Torc.worker_local_id()) of node $(Torc.node_id()) updated A[$idx] from \
           $old_value to $new_value.")
end

function main()
  N = Torc.num_nodes()

  A = Torc.shw_alloc((N,), Int)

  println("[MPI Rank: $(Torc.node_id())] Allocated MPI shared-memory array A ($N integer elements).")

  if Torc.node_id() == 0
      for i in 1:N
          A[i] = 100 * (i - 1)
      end
  end

  println("[MPI Rank: $(Torc.node_id())] Initial values of A: $A.")

  tasks = [Torc.submit(work, i; A = A, node = i-1) for i in 1:Int(N)]

  Torc.wait(tasks)

  println("[MPI Rank: $(Torc.node_id())] Final values of A after all tasks completed: $A.")

  @assert A == [(100 * (i - 1)) * 2 for i in 1:Int(N)]
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `1` worker thread per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
[MPI Rank: 0] Allocated MPI shared-memory array A (4 integer elements).
[MPI Rank: 0] Initial values of A: [0, 100, 200, 300].
[MPI Rank: 3] Worker thread 1 of node 3 updated A[4] from 300 to 600.
[MPI Rank: 2] Worker thread 1 of node 2 updated A[3] from 200 to 400.
[MPI Rank: 0] Worker thread 1 of node 0 updated A[1] from 0 to 0.
[MPI Rank: 1] Worker thread 1 of node 1 updated A[2] from 100 to 200.
[MPI Rank: 0] Final values of A after all tasks completed: [0, 200, 400, 600].
Torcalia [node 0]: created = 4, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 3]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 1]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.191s, average execution time = 0.099s
```

!!! note
    For a practical demonstration of *MPI shared-memory windows* in `Torcalia`, see the [radio-source detection and flux measurement example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/flux_measurement/pipeline.jl). The application combines *MPI shared-memory windows* with *multi-level parallelism* to process **FITS** images extracted from a `tar` archive. It detects radio sources using kappa-sigma clipping and connected-component labeling, and calculates their integrated fluxes and intensity-weighted centers of mass.

## Algorithmic Skeletons

`Torcalia` supports **seven** parallel algorithmic skeletons. By default, skeleton invocations include an implicit barrier that waits for all spawned tasks to complete, while the `map` and `starmap` skeletons additionally support asynchronous variants.

#### Map

The parallel `map` skeleton applies a user-defined function to each element of an input iterable.

In this simple example, we define a function, `work`, that computes the square of each element in the input vector `data`. The vector contains `10` elements, and the `chunksize` is set to `2`.

Based on the specified `chunksize`, the runtime automatically divides the input into `5` chunks and assigns each chunk to a separate task. Each task then applies `work` to the `2` elements in its assigned chunk. Once all tasks have completed, `map` returns the resulting `Vector`.

```julia
import Torcalia as Torc

work(x::Int)::Int = x^2

function main()
  N = 10; chunksize = 2

  data = 1:N

  println("Each task computes the square of $chunksize elements.")
  println("Expected number of tasks = $(ceil(Int, N / chunksize)).")

  results = Torc.map(work, data; chunksize = chunksize)

  @assert results == [x^2 for x in data]

  println("Resulting vector: $results.")
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker thread per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Each task computes the square of 2 elements.
Expected number of tasks = 5.
Resulting vector: [1, 4, 9, 16, 25, 36, 49, 64, 81, 100].
Torcalia [node 0]: created = 5, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.149s, average execution time = 0.010s
```

Unlike `map` which blocks execution until all tasks complete, `map_async` returns immediately with an `AsyncResult` handle, allowing the caller to continue execution while tasks are processed in the background.

In the following example, the primary application task invokes `map_async` twice to process vectors `A` and `B`, using `workA` and `workB` as the respective user-defined functions. While these computations execute asynchronously, the master process's main thread continues executing the primary application task by processing a third vector, `C`, and doubling each of its elements. Once the processing of `C` is complete, the main thread calls `Torcalia.get` on both `AsyncResult` handles to wait for the corresponding computations to complete and retrieve their results, which are then printed.

!!! note
    Both `workA` and `workB` incorporate an artificial delay of `10` milliseconds per invocation to clearly illustrate the difference between synchronous and asynchronous execution using `map` and `map_async`, respectively.

```julia
import Torcalia as Torc

function workA(x::Int)::Int
  sleep(0.01)

  x - 5
end

function workB(x::Int)::Int
  sleep(0.01)

  4 * x
end

function main()
  N = 1_000; chunksize = 50

  A = 1:N; B = 2*A; C = 3*A

  tasksA = Torc.map_async(workA, A; chunksize = chunksize)
  tasksB = Torc.map_async(workB, B; chunksize = chunksize)

  resultsC = 2 * C

  println("Processing of vector C completed.")

  if !(Torc.ready(tasksA) && Torc.ready(tasksB))
      println("Waiting for processing of vectors A and B to complete.")
  end

  resultsA = Torc.get(tasksA)
  resultsB = Torc.get(tasksB)

  println("Processing of vectors A and B completed.")

  @assert resultsA == [x - 5 for x in A]
  @assert resultsB == [4 * x for x in B]
  @assert resultsC == [2 * x for x in C]
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `4` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 4 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Processing of vector C completed.
Waiting for processing of vectors A and B to complete.
Processing of vectors A and B completed.
Torcalia [node 0]: created = 40, executed = 10, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 10, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 2]: created = 0, executed = 10, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [node 3]: created = 0, executed = 10, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 1.251s, average execution time = 0.575s
```

!!! tip
    For a complete example demonstrating how `map_async` enables multiple independent computations to proceed concurrently, see [this example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/asynchronous/map_async.jl).

#### Starmap

Unlike `map`, which passes each element of the input iterable to the user-defined function as a single argument, `starmap` unpacks each element and passes its individual components as separate arguments.

```julia
import Torcalia as Torc

work(x::Int, y::Int, a::Int, b::Int)::Int = (x + y + a) * b

function main()
  N = 10; chunksize = 2

  data = [(i, i * 2) for i in 1:N]

  a = 4; b = 2

  println("Each task computes the work function for $chunksize elements.")
  println("Expected number of tasks = $(ceil(Int, N / chunksize)).")

  results = Torc.starmap(work, data; chunksize = chunksize, args = (a, b))

  @assert results == [(x + y + a) * b for (x, y) in data]
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Each task computes the work function for 2 elements.
Expected number of tasks = 5.
Resulting vector: [14, 20, 26, 32, 38, 44, 50, 56, 62, 68].
Torcalia [node 0]: created = 5, executed = 3, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.170s, average execution time = 0.010s
```

!!! note
    For brevity, a separate usage example for `starmap_async` is not included here, as it is the asynchronous counterpart of `starmap` and follows an execution model analogous to that of `map_async`, which has already been discussed in detail. Nevertheless, an illustrative example of `starmap_async` is available [here](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/asynchronous/starmap_async.jl).

    In addition, a separate example available [here](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/algorithmic-skeletons/asynchronous/async_processing.jl) demonstrates the combined use of both asynchronous algorithmic skeletons provided by `Torcalia`, illustrating how its high-level API facilitates *asynchronous processing*.

#### Reduce

The parallel `reduce` skeleton applies a user-defined reduction function to the elements of an input `Vector` or `Matrix`, combining them into a single result or a collection of partial results, depending on the specified reduction `mode` and `direction`.

In this example, we use the `+` operator as the reduction operation to demonstrate `Vector` reduction, row-wise and column-wise `Matrix` reductions in `"1d"` mode, and progressive `Matrix` reduction to a scalar in `"2d"` mode.

```julia
import Torcalia as Torc

function main()
    vec = [1, 2, 3, 4, 5]
    mat = [1 2 3; 4 5 6; 7 8 9]

    result_vec = Torc.reduce(+, vec)

    @assert result_vec == Base.reduce(+, vec)

    println("Result after vector reduction: $(result_vec).")

    result_1d_col = Torc.reduce(+, mat; direction = :column)

    @assert result_1d_col == [Base.reduce(+, mat[:, i]) for i in 1:size(mat, 2)]

    println("Result after column-wise matrix reduction: $(result_1d_col).")

    result_1d_row = Torc.reduce(+, mat; direction = :row)

    @assert result_1d_row == [Base.reduce(+, mat[i, :]) for i in 1:size(mat, 1)]

    println("Result after row-wise matrix reduction: $(result_1d_row).")

    result_2d = Torc.reduce(+, mat; mode = "2d")

    @assert result_2d == Base.reduce(+, [Base.reduce(+, mat[:, i]) for i in 1:size(mat, 2)])

    println("Result after 2D matrix reduction: $(result_2d).")
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Result after vector reduction: 15.
Result after column-wise matrix reduction: [12, 15, 18].
Result after row-wise matrix reduction: [6, 15, 24].
Result after 2D matrix reduction: 45.
Torcalia [node 0]: created = 13, executed = 7, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 6, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.088s, average execution time = 0.028s
```

#### MapReduce

The parallel `mapReduce` skeleton combines the functionalities of the `map` and `reduce` skeletons. It first applies a user-defined function to each element of an input iterable and then aggregates the resulting values using an associative reduction operation.

In this example, we define a function, `work`, that computes the square of an integer. The `mapReduce` skeleton applies `work` to each element of the input `Vector` and then uses the `+` operator as the reduction operation to calculate the sum of the resulting squared values.

```julia
import Torcalia as Torc

work(x::Int)::Int = x^2

function main()
    N = 20; chunksize = 5

    data = 1:N # [1, 2, 3, ..., 18, 19, 20]

    result = Torc.mapReduce(work, +, data; chunksize = chunksize)

    @assert result == Base.reduce(+, [x^2 for x in data])

    println("Sum of squares from 1 to $N: $result.")
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Sum of squares from 1 to 20: 2870.
Torcalia [node 0]: created = 8, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.132s, average execution time = 0.019s
```

#### MapPairs

The parallel `mapPairs` skeleton applies a user-defined function to every pair of elements formed by the Cartesian product of two input iterables.

In this example, we define a function, `work`, that computes the product of two integers. The `mapPairs` skeleton applies `work` to every pair formed from the two input vectors, producing a `Matrix` of pairwise products.

```julia
import Torcalia as Torc

work(x::Int, y::Int)::Int = x * y

function main()
    N = 5

    A = 1:N # [1, 2, 3, 4, 5]
    B = N:-1:1 # [5, 4, 3, 2, 1]

    results = Torc.mapPairs(work, A, B)

    @assert results == [x * y for x in A, y in B]

    println("Cartesian pairwise products of A and B: $results.")
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Cartesian pairwise products of A and B: [5 4 3 2 1; 10 8 6 4 2; 15 12 9 6 3; 20 16 12 8 4; 25 20 15 10 5].
Torcalia [node 0]: created = 4, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.167s, average execution time = 0.022s
```

#### MapPairsReduce

The parallel `mapPairsReduce` skeleton combines the functionalities of the `mapPairs` and `reduce` skeletons. It first applies a user-defined function to every pair of elements formed by the Cartesian product of two input iterables and then reduces the resulting values using an associative reduction operation.

In this example, we use the same `work` function as in the previous example and apply the `maximum` operation to reduce the resulting values. We demonstrate both `"1d"` and `"2d"` reduction modes, including row-wise and column-wise reduction in `"1d"` mode.

```julia
import Torcalia as Torc

work(a::Int, b::Int)::Int = a * b

function main()
    N = 5

    A = 1:N # [1, 2, 3, 4, 5]
    B = N:-1:1 # [5, 4, 3, 2, 1]

    result_1d_row = Torc.mapPairsReduce(work, max, A, B; mode = "1d", direction = :row)

    @assert result_1d_row == [Base.reduce((x, y) -> max(x, y), [work(x, y) for y in B]) for x in A]

    println("Maximum element in each row of the Cartesian pairwise products of A and B: $result_1d_row.")

    result_1d_col = Torc.mapPairsReduce(work, max, A, B; mode = "1d", direction = :column)

    @assert result_1d_col == [Base.reduce((x, y) -> max(x, y), [work(x, y) for x in A]) for y in B]

    println("Maximum element in each column of the Cartesian pairwise products of A and B: $result_1d_col.")

    result_2d = Torc.mapPairsReduce(work, max, A, B; mode = "2d")

    @assert result_2d == Base.reduce((x, y) -> max(x, y), [work(x, y) for x in A, y in B])

    println("Maximum value among all Cartesian pairwise products of A and B: $result_2d.")
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Maximum element in each row of the Cartesian pairwise products of A and B: [5, 10, 15, 20, 25].
Maximum element in each column of the Cartesian pairwise products of A and B: [25, 20, 15, 10, 5].
Maximum value among all Cartesian pairwise products of A and B: 25.
Torcalia [node 0]: created = 12, executed = 6, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 6, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.071s, average execution time = 0.009s
```

#### Filter

The parallel `filter` skeleton applies a user-defined function to each element of an input iterable and returns only the elements for which the function evaluates to `true`.

In this example, we define a vector of integers, `A`, and a function, `work`, that checks whether a given element is even. The `filter` skeleton returns a new `Vector` containing only the even elements of `A`.

```julia
import Torcalia as Torc

work(x::Int)::Bool = x % 2 == 0

function main()
    N = 20

    A = 1:N # [1, 2, 3, ..., 18, 19, 20]

    results = Torc.filter(work, A)

    @assert results == [x for x in A if iseven(x)]

    println("Even numbers in A: $results.")
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Even numbers in A: [2, 4, 6, 8, 10, 12, 14, 16, 18, 20].
Torcalia [node 0]: created = 4, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.168s, average execution time = 0.006s
```

#### Scan

The parallel `scan` skeleton computes prefix results over an input iterable using a user-defined associative function. It supports both `inclusive` and `exclusive` scans.

In this example, we demonstrate both `inclusive` and `exclusive` scans using the addition operator (`+`) to compute the prefix sums of the elements in an input iterable, `data`. For the exclusive scan, we specify `0` as the identity element through the `identity` argument in the `scan` call.

```julia
import Torcalia as Torc

function main()
    N = 20

    data = 1:N

    results_inclusive = Torc.scan(+, data; mode = "inclusive")

    @assert results_inclusive == cumsum(data)

    println("Results of inclusive scan: $results_inclusive.")

    results_exclusive = Torc.scan(+, data; mode = "exclusive", identity = 0)

    @assert results_exclusive == [0; cumsum(data[1:end-1])]

    println("Results of exclusive scan: $results_exclusive.")
end

Torc.init(main)
```

Example output when launching the `Torcalia` runtime with `2` MPI processes and `2` worker threads per process:
```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 3,0 <path/to/script>.jl
Torcalia: main starts
Results of inclusive scan: [1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 66, 78, 91, 105, 120, 136, 153, 171, 190, 210].
Results of exclusive scan: [0, 1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 66, 78, 91, 105, 120, 136, 153, 171, 190].
Torcalia [node 0]: created = 16, executed = 8, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 8, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.069s, average execution time = 0.013s
```