# Runtime Statistics

When the `Torcalia` runtime shuts down, every MPI process prints a summary of the tasks that it handled, and `MPI rank 0` prints the average pending and execution times of all tasks. For example, the [Master-Worker Example](../getting_started/first_steps.md#Master-Worker-Example) with `2` MPI processes prints:

```console
Torcalia [node 0]: created = 8, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 1
Torcalia [node 1]: created = 0, executed = 4, stole = 0, stolen = 0, steal_attempts = 0, max_queue_depth = 0
Torcalia [tasks]: average pending time = 1.643s, average execution time = 1.003s
```

## Counters per MPI Process

| Field | Meaning |
|:------|:--------|
| `created` | Number of tasks submitted on this MPI process, whichever process executes them. A task submitted with a `callback` counts twice, since its callback is a task of its own. |
| `executed` | Number of tasks executed on this MPI process, whichever process submitted them, including callbacks. |
| `stole` | Number of tasks that this MPI process obtained from other processes through work stealing. |
| `stolen` | Number of tasks that other MPI processes obtained from this process through work stealing. |
| `steal_attempts` | Number of work-stealing requests sent by the worker threads of this MPI process, whether they returned tasks or not. |
| `max_queue_depth` | Deepest [spawning level](nested.md#Spawning-Levels) of the tasks submitted on this MPI process: `1` for tasks submitted by the primary application task, `2` for the tasks that they submit, and so on, up to `10`. It is `0` if the process submitted no task. |

Tasks that the runtime submits for its own purposes, e.g., to allocate an MPI shared-memory window on every process or to remove an MPI process, are not counted.

## Average Times

The last line is printed by `MPI rank 0` and averages over the tasks of all MPI processes:

- **Pending time**: the time from the submission of a task until a worker thread starts executing it, which is mostly the time that the task spends in queues. For a task executed on another MPI process, it also includes the time needed to transfer the task and its result, since it is measured with the clock of the process that submitted the task.

- **Execution time**: the time from the start to the end of the execution of a task. For a task that calls `wait`, it includes the time spent waiting, during which its thread executes other tasks (see [Threads and Roles](runtime.md#Threads-and-Roles)).

## Reading the Statistics

- **Load balance.** The `executed` counters show how the work was distributed across the MPI processes. Since every submitted task is executed exactly once, the `created` and `executed` counters have the same sum over all processes.

- **Work stealing.** A nonzero `stole` counter shows that work stealing moved tasks to idle MPI processes. Over all processes, the `stole` and `stolen` counters have the same sum. Many more `steal_attempts` than stolen tasks mean that idle worker threads repeatedly found no work to steal, which is common at the end of an application, when few tasks remain.

- **Pending time.** When many more tasks are submitted than there are worker threads, the pending time grows with the length of the queues, since later tasks wait for earlier ones. A pending time much larger than the execution time is then expected. Otherwise, it can indicate an uneven distribution of tasks (see [Task Scheduling](scheduling.md)).

- **Compilation.** The first execution of a task function includes the time Julia needs to compile it, which can dominate the averages of short runs.

!!! note
    The summary is printed with `println`, independently of the level of the `Torcalia` logger. The lines of different MPI processes may appear in any order. An MPI process removed with `remove_worker` prints its line when it is removed, and its times are included in the averages printed at shutdown (see [Dynamic Worker Management](workers.md)).
