# Tasks and Futures

Inspired by [PEP 3148](https://peps.python.org/pep-3148/), `Torcalia` provides a high-level interface similar to Python's [concurrent.futures](https://docs.python.org/3/library/concurrent.futures.html) module.

Tasks are submitted through the `submit` function, which asynchronously schedules their execution and returns a *future* representing the pending result of the task function. Execution parameters, including the scheduling policy for the submitted task, can be specified as keyword arguments to `submit`.

Upon task completion, the result is stored in the corresponding *future* object and can be retrieved using the `result` method. Synchronization is achieved through the `wait` function, which blocks the execution of the calling task until a specified set of previously submitted tasks have been completed.

## Task Management Routines

```@docs
Torcalia.submit
Torcalia.wait(::Union{Vector{Torcalia.Future}, Torcalia.Future, Nothing})
Torcalia.submit_wait
Torcalia.result
Torcalia.input
Torcalia.kw_input
```

!!! note
    A `Future` received by a task running on another MPI process (e.g., as an argument) carries the result of the task it refers to, but carries its arguments only when their types cannot contain other `Future` objects. Otherwise, `input` and `kw_input` raise an error on that process; the arguments remain available on the process that submitted the task.

## Task Handles and Priorities

```@docs
Torcalia.Future
Torcalia.TaskPriority
Torcalia.TaskPriorityLevel
```

## Asynchronous Skeleton Results

!!! info "Important"
    By default, skeleton invocations in `Torcalia` include an implicit barrier that waits for all spawned tasks to complete. The `map` and `starmap` skeletons also provide asynchronous variants that return an `AsyncResult` object representing the ongoing computation and its eventual result.

```@docs
Torcalia.AsyncResult
Torcalia.ready
Torcalia.wait(::Torcalia.AsyncResult)
Torcalia.get
```

## Writing Task Functions

Every MPI process runs the same script, so the functions, types, and global variables that the script defines at its top level exist on every process. A task function can be any such function, a function of a loaded package, or a closure. The following rules apply to all of them.

### Arguments and Results

When a task runs on the MPI process that submitted it, its arguments are passed by reference, as in an ordinary function call. When it runs on another process, its arguments are serialized and copied to that process, and its result is copied back. Consequently, changes that a task makes to its arguments are visible to the caller only in the first case:

```julia
import Torcalia as Torc

function bump!(v::Vector{Int})
  v[1] += 1
  (Torc.node_id(), v[1])
end

function main()
  v = [0]

  for node in 0:Torc.num_nodes() - 1
    task = Torc.submit(bump!, v; node = node)
    Torc.wait(task)

    println("bump! on node $(Torc.result(task)[1]) returned $(Torc.result(task)[2]); the caller sees v = $v")
  end
end

Torc.init(main)
```

```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
bump! on node 0 returned 1; the caller sees v = [1]
bump! on node 1 returned 2; the caller sees v = [1]
Torcalia [node 0]: created = 2, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 1, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 0.086s, average execution time = 0.008s
```

Since the placement of a task depends on the scheduling policy, on work stealing, and on the number of MPI processes, a task function should **return** its output instead of modifying its arguments. The same applies to the variables captured by a closure, which are copied together with the closure. To share large arrays between tasks without copying them, see [MPI Shared-Memory Windows](shared_memory.md) and [Distributed Shared Memory](argodsm.md).

### Global Variables

Each MPI process has its own copy of the global variables of the script. A task that modifies a global variable changes the copy of the process on which it runs, which is not visible to the other processes. Use the results of tasks, rather than global variables, to collect values across processes.

### Futures Between MPI Processes

A *future* passed to a task as an argument is a data dependency of the task (see [Task Dependencies](#Task-Dependencies)): the task is sent to another MPI process only after the task of the future has completed, so the copy that it receives holds the result.

A future that reaches another MPI process in any other way, e.g., as the result of a task or as a variable captured by a closure, is a copy that is never updated. If its task had not completed when the copy was sent, waiting for it, reading its result, or passing it to a new task fails with an error. Pass futures to tasks as arguments, and return the results of tasks rather than their futures:

```julia
f = Torc.submit(work, 1)

g = Torc.submit(x -> Torc.result(x) + 1, f)    # f is a dependency of g
h = Torc.submit(() -> Torc.result(f) + 1)      # fails if h runs on another MPI process before f completes
```

!!! note
    Waiting for a future received from another MPI process before its task completed is planned for a future release.

### Child Tasks

When the main function returns, the runtime executes the tasks that the main function submitted but did not wait for, before it shuts down. It does not do the same for the tasks submitted by other tasks: a task should wait for the tasks that it submits, e.g., with `wait()`, or they may never be executed.

```julia
child(x) = println(x)
parent(x) = (Torc.submit(child, x); Torc.wait())    # without wait(), child may never be executed

Torc.init() do
    Torc.submit(parent, 1)    # executed before shutdown, even without wait()
end
```

!!! note
    Executing all pending tasks before the runtime shuts down is planned for a future release.

### Concurrency

Tasks of the same MPI process run concurrently on different threads. If they update shared mutable state, such as a global variable or an argument that several tasks share, the updates must be protected with a lock or performed with atomic operations, as in [Reduction Operations](#Reduction-Operations).

A task must never *busy-wait* for another task, e.g., by spinning until a flag is set. The waiting task would occupy a worker thread that could otherwise execute the task it waits for, which can deadlock the application. Use `wait`, which executes other tasks while the awaited ones are pending.

### Errors

If a task throws an exception, `Torcalia` reports the exception and the stack trace of the failed task, and it aborts all MPI processes, so that the application does not hang. The same applies to the primary application task. For example, the following program fails in the third task:

```julia
import Torcalia as Torc

fails(x::Int) = x == 3 ? error("bad input: $x") : x

function main()
  tasks = [Torc.submit(fails, i) for i in 1:4]

  Torc.wait(tasks)
end

Torc.init(main)
```

```console
$ mpiexecjl -np 2 julia --project=<path/to/julia/environment> --threads 2,0 <path/to/script>.jl
Torcalia: main starts
2026-12-23 21:23:25.077 [runtime.logger ERROR] Torcalia: a task (function `fails`) failed on MPI process 0; aborting all MPI processes
bad input: 3
Stacktrace:
  [1] error(s::String)
    @ Base ./error.jl:44
  [2] fails(x::Int64)
    @ Main /path/to/script.jl:3
  ⋮
Abort(1) on node 0 (rank 0 in comm 496): application called MPI_Abort(comm=0x84000002, 1) - process 0
```

Errors that the application expects and can recover from should therefore be caught inside the task function, which can return a value that signals the failure to the caller.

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
