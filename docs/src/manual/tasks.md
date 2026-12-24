# Tasks and Futures

Inspired by [PEP 3148](https://peps.python.org/pep-3148/), `Torcalia` provides a high-level interface similar to Python's [concurrent.futures](https://docs.python.org/3/library/concurrent.futures.html) module.

Tasks are submitted through the `submit` function, which asynchronously schedules their execution and returns a *future* representing the pending result of the task function. Execution parameters, including the scheduling policy for the submitted task, can be specified as keyword arguments to `submit`.

Upon task completion, the result is stored in the corresponding *future* object and can be retrieved using the `result` method. Synchronization is achieved through the `wait` function, which blocks the execution of the calling task until a specified set of previously submitted tasks have been completed.

## Task Management Routines

```julia
submit(func::Function, args...;
       node::Int = -1,
       callback::Union{Function, Nothing} = nothing,
       async_callback::Bool = true, forced_node::Bool = false,
       priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
       distribution_policy::Union{Function, Tuple, Symbol, Nothing} = nothing,
       kwargs...)::Torcalia.Future
```

Creates and submits a task for asynchronous execution of the function `func` with the given positional (`args`) and keyword (`kwargs`) arguments.

Returns a `Future` object that can be used to retrieve the result of the task once it has completed.

- `node`: The rank of the MPI process to which the task should be assigned. If not specified, the task is assigned according to the current scheduling policy, which can be configured via the `TORCALIA_DISTRIBUTION_POLICY` environment variable or by calling `Torcalia.set_scheduling_policy`.

- `callback`: A `Function` invoked on the MPI process that submitted the task when the task completes and its results become available. The callback is called with the task's execution results as input. If `async_callback` is `true`, the callback is scheduled for asynchronous execution; otherwise, it is executed immediately.

- `forced_node`: Determines whether the task is pinned to the target MPI process (default: `false`). If `true`, the task remains assigned to that process and cannot be stolen by workers on other processes. If `false`, the task may be stolen by worker threads on other MPI processes when work stealing is enabled.

- `priority`: Specifies the task's priority level. Supported values are `TaskPriority.low`, `TaskPriority.medium`, and `TaskPriority.high` (default: `TaskPriority.low`).

- `distribution_policy`: If specified, this argument overrides both the `node` parameter and the default task distribution policy for the submitted task. It can be a user-provided `Function`, a `Tuple`, or a `Symbol` specifying the desired distribution policy (e.g., `:ROUND_ROBIN`). When a `Function` is provided, either directly or as part of a tuple, it must return the rank of the MPI process to which the task will be assigned. In the `Tuple` form, the function is invoked with the specified arguments.

```julia
wait(tasks::Union{Vector{Torcalia.Future}, Torcalia.Future, Nothing} = nothing;
     return_completed::Bool = false)::Union{Vector{Torcalia.Future}, Nothing}
```

Blocks the execution of the calling task until the specified task or tasks have completed.

If `tasks` is omitted, waits for all child tasks spawned by the calling task to complete.

If `return_completed` is `true`, returns a `Vector` of `Future` objects corresponding to the completed tasks. When `tasks` is omitted, these are the child tasks of the calling task that completed since its previous `wait()` without `tasks`, except those it has already waited for with `wait(tasks)`.

!!! info "Important"
    Since v0.2.0, `wait()` releases the runtime's references to the tasks it waited for, with or without `tasks`, so that a long-running program does not keep every task it ever submitted in memory. Consequently, `wait(; return_completed = true)` no longer returns all the child tasks that completed since the start of the program, but only those described above. A `Future` returned by `submit` remains valid as long as it is referenced, and its result can be read at any time.

```julia
submit_wait(func::Function, args...; kwargs...)
```

Implements the *submit-wait* pattern by submitting `func` for execution with the provided positional (`args`) and keyword (`kwargs`) arguments, waiting for the submitted task to complete, and returning its result.

```julia
result(task::Torcalia.Future)
```

Returns the output of the task function stored in the descriptor of `task`. If the task has not completed yet, waits for it first, as `wait(task)` does.

```julia
input(task::Torcalia.Future)
```

Returns the positional arguments of the task function stored in the descriptor of `task`.

```julia
kw_input(task::Torcalia.Future)
```

Returns the keyword arguments of the task function stored in the descriptor of `task`.

!!! note
    A `Future` received by a task running on another MPI process (e.g., as an argument) carries the result of the task it refers to, but carries its arguments only when their types cannot contain other `Future` objects. Otherwise, `input` and `kw_input` raise an error on that process; the arguments remain available on the process that submitted the task.

!!! info "Important"
    By default, skeleton invocations in `Torcalia` include an implicit barrier that waits for all spawned tasks to complete. The `map` and `starmap` skeletons also provide asynchronous variants that return an `AsyncResult` object representing the ongoing computation and its eventual result.

```julia
ready(skeleton::AsyncResult)::Bool
```

Returns `true` if all tasks associated with the asynchronous algorithmic skeleton represented by `skeleton` have completed, and `false` otherwise.

```julia
wait(skeleton::AsyncResult)
```

Waits until all tasks associated with the asynchronous algorithmic skeleton represented by `skeleton` have completed.

```julia
get(skeleton::AsyncResult)
```

Waits for all tasks associated with the asynchronous algorithmic skeleton represented by `skeleton` to complete and returns the resulting `Vector`.

## Examples

### Submit and Wait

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

### Task Arguments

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

### Task Dependencies

As described in the [Software Architecture](../explanation/architecture.md) section, task functions can accept *futures* (task descriptors) referring to the results of previously submitted tasks, thereby expressing *data dependencies*. The runtime system **automatically** detects these dependencies and **dynamically** schedules ready tasks across available processing units to exploit concurrency.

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

### Callback Functions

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
Thread 1 on node 0: Callback 1 -> Result = 4
Thread 1 on node 0: Callback 1 -> Result = 16
Task 1: 1² = 1.
Task 2: 2² = 4.
Task 3: 3² = 9.
Task 4: 4² = 16.
Torcalia [node 0]: created = 8, executed = 6, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 2, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.087s, average execution time = 0.013s
```

!!! note
    By design, the manager thread of each MPI process is the thread with the highest ID. Since each process in this example is started with two threads, the manager thread has ID `2`, and it does not execute user code.

    When a task is submitted on one rank but executed on another, its result is returned to the manager thread of the submitting rank. If the task has a synchronous callback (`async_callback = false`), the manager thread does not execute the callback itself, so that it keeps serving MPI messages. Instead, it enqueues the callback as a high-priority task on its own rank, where a worker thread executes it. The task is marked as completed once its callback has been executed. Since all tasks in this example are submitted on `rank 0`, the callbacks of the two tasks executed on `rank 1` are executed by worker thread `1` of `rank 0`.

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
