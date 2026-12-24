# Task Scheduling

## Scheduling Policies

```julia
set_scheduling_policy(policy::Symbol, weights::Union{Vector{Int}, Nothing} = nothing)
```

Sets the task scheduling policy used by the `Torcalia` runtime.

The `policy` argument specifies the scheduling policy and must be one of the following `Symbols`:

- `:ROUND_ROBIN`: Distributes tasks across MPI processes in a round-robin (cyclic) fashion.

- `:WRR`: Distributes tasks according to the specified `weights`, with one weight per MPI process.

- `:LOCAL`: Assigns each task to the MPI process that submitted it.

- `:RANDOM`: Assigns each task to a randomly selected MPI process.

The `weights` argument is used only when `policy` is `:WRR`. It must be a vector of integers, with each element specifying the relative computational capacity of the corresponding MPI node. These weights determine the proportion of tasks assigned to each node.

For example, given four MPI nodes and weights `[1, 1, 2, 3]`, tasks are distributed according to a `1:1:2:3` ratio. Thus, nodes `0` and `1` receive an equal share of tasks, node `2` receives twice as many tasks as either node `0` or node `1`, and node `3` receives three times as many tasks, assuming a sufficiently large number of tasks (see [Task Scheduling Policies](#Task-Scheduling-Policies)).

For all other policies, `weights` is ignored.

!!! tip
    Standard *round-robin* scheduling is a special case of `WRR` in which all MPI nodes are assigned an equal weight of `1`.

!!! note
    For a detailed overview of the scheduling policies supported by `Torcalia`, including how to configure them using `Torcalia.set_scheduling_policy`, see [this example](https://github.com/CEID-HPCLAB/Torcalia.jl/blob/main/examples/scheduling-policies/set_policy.jl).

```julia
get_scheduling_policy()::Torcalia.DistributionPolicy
```

Returns the task scheduling policy used by the `Torcalia` runtime environment.

## Work-Stealing Control

```julia
enable_stealing()
```

Activates the inter-node work stealing mechanism.

```julia
disable_stealing()
```

Deactivates the inter-node work stealing mechanism.

```julia
is_stealing_enabled()::Bool
```

Returns `true` if the inter-node work stealing mechanism is enabled, and `false` otherwise.

!!! warning
    Work stealing is disabled by default. Call `Torcalia.enable_stealing` to activate the work-stealing mechanism.

!!! tip
    Enabling work stealing is recommended for applications with irregular workloads.

## Examples

### Task Scheduling Policies

In the current release (`v0.3.0`), `Torcalia` supports **four** task scheduling policies:

- **Round-Robin (default)**: Tasks are distributed across MPI processes in a cyclic manner. For example, with `8` tasks and `2` MPI processes, each running `2` worker threads, tasks `1`, `2`, `5`, and `6` are assigned to `MPI rank 0`, while tasks `3`, `4`, `7`, and `8` are assigned to `MPI rank 1`.

- **Weighted Round-Robin**: Tasks are distributed across MPI processes according to user-defined weights. This policy is particularly useful in heterogeneous computing environments. For example, with `8` tasks and `3` MPI processes, each running `2` worker threads, and weights of `1`, `1`, and `2` for `MPI ranks 0`, `1`, and `2`, respectively, tasks `1` and `5` are assigned to `MPI rank 0`, tasks `2` and `6` to `MPI rank 1`, and tasks `3`, `4`, `7`, and `8` to `MPI rank 2`.

- **Local**: Each task is assigned to the MPI process that submitted it.

- **Random**: Each task is assigned to a randomly selected MPI process.

!!! tip
    The task scheduling policy used by `Torcalia` can be configured either through the `TORCALIA_DISTRIBUTION_POLICY` environment variable (see [Environment Variables](configuration.md#Environment-Variables)) or at runtime by calling `Torcalia.set_scheduling_policy` (see [Scheduling Policies](#Scheduling-Policies)).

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

### Task Prioritization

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

### Task Pinning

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

### Work Stealing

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
