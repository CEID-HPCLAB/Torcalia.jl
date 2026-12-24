# Software Architecture

In `Torcalia`, an application is abstracted into a hierarchy of tasks, with user code serving as the *top-level* task. Parallelism is expressed through task submissions, each defined by a user-provided function with optional positional and/or keyword arguments.

Arguments may include *futures* referring to the results of previously submitted tasks, thereby expressing *data dependencies*. The runtime system **automatically** detects these dependencies and **dynamically** schedules ready tasks across available processing units to exploit concurrency, ensuring load balancing.

!!! note
    Explicit synchronization between tasks is provided through high-level functions, enabling users to precisely coordinate task execution when required. Execution parameters, such as *processor affinity* and *priority level*, can also be specified in task submissions, providing fine-grained control over task scheduling.

As shown in **Figure 1**, the runtime engine of `Torcalia` is based on a decentralized model, on top of which an **MPI+X** parallelism scheme is employed for the concurrent execution of tasks. Inter-node communication relies on the [MPI.jl](https://github.com/JuliaParallel/MPI.jl), which provides Julia bindings for MPI, while intra-node parallelism is supported by Julia's [Threads](https://docs.julialang.org/en/v1/base/multi-threading/#Base.Threads) module. Within each MPI process, inter-thread coordination is achieved through thread-safe queues, including a lock-free queue adapted from [ConcurrentCollections.jl](https://github.com/JuliaConcurrent/ConcurrentCollections.jl).

```@raw html
<figure class="torcalia-figure">
  <img class="only-light" src="https://raw.githubusercontent.com/CEID-HPCLAB/Torcalia.jl/main/docs/Fig1_light.png" width="98%" alt="Overview of the Torcalia AMT runtime system.">
  <img class="only-dark" src="https://raw.githubusercontent.com/CEID-HPCLAB/Torcalia.jl/main/docs/Fig1_dark.png" width="98%" alt="Overview of the Torcalia AMT runtime system.">
  <figcaption>Figure 1: High-level architecture of the Torcalia AMT runtime system</figcaption>
</figure>
```

## Execution Model

A `Torcalia`-based application consists of multiple MPI processes ❶ running on cluster nodes, each hosting a fixed-size pool of Julia worker threads ❷. In addition to these threads, each MPI process maintains a dedicated manager thread ❸ that handles all remote task- and data-coordination operations, such as serving incoming task stealing requests. These operations are performed asynchronously using explicit MPI primitives that remain **completely transparent** to the user.

!!! warning
    If the manager thread of an MPI process fails with an error, the process reports the error and aborts all MPI processes, so that the application terminates with a diagnostic instead of waiting indefinitely for messages that will never be served.

Using MPI-2 dynamic process management routines, the number of MPI processes can be **dynamically adjusted** at runtime (see [Dynamic Worker Management](../manual/workers.md)), which is particularly useful for workloads with time-varying computational demands. Moreover, tasks can be spawned at multiple parallelism levels from any participating MPI process, enabling **nested parallelism** (see [Nested Parallelism](../manual/nested.md)).

!!! info "Important"
    In addition to task-based execution, `Torcalia` supports MPI's **SPMD** programming model allowing direct integration of MPI code (see [MPI Interoperability](../manual/spmd.md#MPI-Interoperability)). This enables existing MPI-based applications to incorporate task-based parallelism without modifying their established communication code, addressing a key barrier to adopting AMT runtimes in legacy HPC codebases.

!!! note
    In pure multithreaded mode, all threads participate in task execution, and communication takes place exclusively through shared memory. Consequently, no dedicated manager thread is required.

!!! note
    All MPI processes participate in task execution without a dedicated master process.

## Task Scheduling

Upon task submission, a scheduling policy determines the MPI rank to which each task is assigned (see [Task Scheduling Policies](../manual/scheduling.md#Task-Scheduling-Policies)). Multiple policies are provided, including *round-robin* and *weighted round-robin*. User-defined policies are also supported, allowing application-specific knowledge to be incorporated into runtime decisions.

Each MPI rank maintains *hierarchical task queues* ❹, into which the assigned ready-to-run tasks are placed according to their priority and spawning level.

Worker threads continuously extract tasks from these local queues, with high-priority tasks served first, process each task upon retrieval, and return the corresponding result to the manager thread of the MPI rank that spawned the task.

Among *general-purpose* tasks, i.e., those assigned the default priority, tasks from higher spawning levels (*coarse-grained* tasks) are prioritized, while tasks at the same level are retrieved in FIFO order.

!!! info "Important"
    By decoupling workers from tasks, worker threads **never block** within the dispatch loop. Whenever a task reaches a synchronization point and waits for the completion of previously submitted tasks, the worker suspends its execution and proceeds with another pending task. Once the awaited tasks have been completed, the worker resumes execution of the suspended task.

## Work Stealing

Beyond *work sharing*, `Torcalia` also employs a *work stealing* mechanism that follows an *on-demand* approach, initiating work stealing only when needed, without requiring global knowledge of system load.

Specifically, an idle worker thread first attempts to retrieve work from its local workpile. If no tasks are available locally, it issues a synchronous task stealing request to the manager thread of another MPI process, starting from a randomly chosen rank so that idle workers on different processes do not all query the same process first. The victim hands out half of the tasks available for stealing (at least one, and at most `TORCALIA_STEAL_MAX`), starting from the coarsest ones, i.e., those spawned at the outermost nesting levels, which carry the most work. The thief executes the first stolen task immediately and queues the rest locally, where they can be picked up by the other worker threads of its process. If the request yields no work, the worker proceeds to the next rank and repeats the process until pending tasks are obtained or all MPI ranks have been queried.

!!! info "Important"
    This *work-first, help-then* policy provides adaptive load balancing, minimizing processor idle time even for highly irregular workloads (see [Work Stealing](../manual/scheduling.md#Work-Stealing)).

## Distributed Shared Memory (DSM)

`Torcalia` builds on `ArgoDSM` [[5](https://dl.acm.org/doi/10.1145/2749246.2749250)], a state-of-the-art page-based DSM (PDSM) system, to provide application-level support for software-distributed shared memory (S-DSM) ❺.

!!! note
    DSM systems provide coherent global address spaces across distributed memory environments, extending the shared-memory programming model beyond the scale of single-node systems. PDSM is a common approach to S-DSM that implements the shared memory abstraction through the virtual memory system.

Users only need to explicitly allocate the corresponding shared memory regions through the `pdsm_alloc` function, available on the `ArgoDSM` branch (see [Distributed Shared Memory](../manual/argodsm.md)). The runtime transparently manages the underlying communication and synchronization using the primitives provided by `ArgoDSM`, allowing the allocated data to be accessed within tasks as in shared-memory programming.

Beyond PDSM, `Torcalia` also supports the *MPI shared memory* paradigm, enabling processes within a shared memory island to directly map memory regions into a global shared address space. Shared-memory windows are allocated through the `shw_alloc` function, while the underlying MPI-3 RMA operations are handled internally by the runtime (see [MPI Shared-Memory Windows](../manual/shared_memory.md)).

!!! info "Important"
    This paradigm can reduce memory consumption by avoiding data replication across tasks running on different MPI processes.

## Parallel Algorithmic Skeletons

`Torcalia` provides built-in support for **seven** parallel algorithmic skeletons, including `map`, `filter`, and `reduce`.

!!! note
    Algorithmic skeletons are generic, high-level programming constructs that abstract common data-parallel computation patterns. Derived from higher-order functions, they can be parameterized with application-specific sequential code while their parallel orchestration is encapsulated by a runtime system. By composing skeletons, users can build structured, high-level specifications of complex parallel workflows.

Each skeleton is exposed as a function that typically takes two main arguments: one or more iterable objects containing the input data and a user-defined function specifying the operation to be applied to them (see [Algorithmic Skeletons](../manual/skeletons.md)). Internally, the runtime system decomposes the underlying computation pattern into a set of asynchronous tasks and transparently orchestrates their parallel execution.

!!! info "Important"
    In `Torcalia`, algorithmic skeletons can be composed sequentially, by passing the output of one skeleton as input to another, or hierarchically, by nesting one skeleton within another.

!!! note
    To the best of our knowledge, `Torcalia` is the first Julia-native AMT runtime system to support *skeletal programming* across both shared and distributed memory environments.
