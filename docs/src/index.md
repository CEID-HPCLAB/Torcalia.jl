# Torcalia.jl

**Torcalia.jl** is a platform-agnostic, high-performance package for **asynchronous many-task (AMT) parallelism** in Julia. Built on top of **Message Passing Interface (MPI)** and Julia's native multithreading, it employs a decentralized model to dynamically orchestrate the concurrent execution of tasks across both shared and distributed memory platforms.

By combining intra-node **work sharing** with inter-node **work stealing**, Torcalia provides **adaptive load balancing**, achieving efficient resource utilization across both regular and irregular workloads. Moreover, tasks can be nested arbitrarily, enabling applications to exploit **multiple levels** of parallelism, while the runtime engine can dynamically switch to the native Single Program Multiple Data (SPMD) programming model for direct integration of MPI code. Beyond the task-based paradigm, Torcalia supports **skeletal programming**, offering high-level abstractions that facilitate the implementation of parallel applications at scale.

```@raw html
<figure class="torcalia-figure">
  <video class="only-light" src="assets/demo_light.mp4" controls autoplay loop muted playsinline preload="metadata" style="width: 100%;"></video>
  <video class="only-dark" src="assets/demo_dark.mp4" controls autoplay loop muted playsinline preload="metadata" style="width: 100%;"></video>
  <figcaption>A one-minute tour of Torcalia.jl.</figcaption>
</figure>
```

> For a detailed description of the AMT programming model, runtime architecture, and implementation of `Torcalia.jl` please refer to our [preprint](https://arxiv.org/pdf/2611.30776).

## Asynchronous Many-Task (AMT) Parallelism

In the *post-Moore* era, the ever-increasing demand for computational power has made cluster environments the prevalent platform for high-performance computing (HPC).

However, the growing heterogeneity of modern parallel computing systems, in both hardware and software, poses significant **programmability** and **portability challenges**, often hindering efficient resource utilization. In this evolving landscape, **AMT programming models** have emerged as a productive alternative to address these challenges, providing a **high-level** paradigm for expressing parallelism across the hierarchical architecture of contemporary HPC systems.

In task-based programming, applications are expressed as collections of **fine-grained tasks** that can be spawned at **different levels of parallelism** and executed across the processing units of a single node, a cluster, or a supercomputer. The tasks can be completely decoupled or part of an iterative algorithm in which the results of each step guide the next. Moreover, they can be regular or irregular, with varying granularity. Their execution is delegated to a **runtime system**, which dynamically schedules individual tasks across the available resources while respecting the underlying dependency graph.

This allows programmers to focus on the problem at hand, abstracting away low-level execution concerns such as **load balancing**, **synchronization**, and **communication**. Such an abstraction is particularly attractive for **irregular**, **adaptive**, or **non-iterative workloads**, which are characterized by unpredictable dependencies, variable task execution times, and dynamic resource requirements, and are therefore challenging to implement efficiently using static loop-based decompositions or conventional bulk-synchronous parallel (BSP) models.

!!! note
    Common examples of such applications include adaptive mesh refinement, particle-based methods, graph-based computations, and Markov Chain Monte Carlo (MCMC) algorithms.

!!! note
    For a detailed overview of AMT parallel programming models, their key characteristics, and their applications, see [[1](https://link.springer.com/article/10.1007/s11227-018-2238-4), [2](https://dl.acm.org/doi/10.1145/3840389)].

## Features

At the application level, `Torcalia.jl` exposes a **high-level** API compatible with [Python Enhancement Proposal (PEP) 3148](https://peps.python.org/pep-3148/), abstracting task submission and synchronization through `submit` and `wait` calls. Moreover, a comprehensive set of **parallel algorithmic skeletons** is provided, enabling researchers from diverse domains to seamlessly scale their workloads from local workstations to multi-node clusters.

Overall, `Torcalia` aims to extend Julia's HPC ecosystem by providing a **portable Julia-native** AMT runtime system that:

- Offers an **intuitive** programming model which simplifies the expression of task-based parallelism across both shared and distributed memory environments.

- Adopts an **MPI+X** model, transparently leveraging MPI primitives for inter-node communication and Julia-native multithreading for intra-node parallelism, while allowing MPI operations to be invoked at the application level. Dynamic switching to the typical **SPMD execution model** is also supported.

- Supports **nested parallelism**, facilitating the implementation of parallel recursive algorithms.

- Automatically detects and orchestrates **data dependencies** between tasks.

- Takes advantage of MPI internally in a way that is transparent to the user but also allows the use of **legacy MPI code** at the application level.

- Integrates **inter-node work stealing** for load balancing, enhanced by a set of task distribution policies that can be customized by the user.

- Provides high-level functions that enable the use of **software-distributed shared memory (S-DSM)** at the application level.

- Supports a wide range of **parallel algorithmic skeletons**, including `map`, `reduce`, `mapReduce`, and `filter`.

- Enables **dynamic spawning** and **termination** of MPI worker processes at runtime.

- Exposes the above features through a **user-friendly API** that encapsulates asynchronous task execution via **futures** (task descriptors).

!!! note
    The core execution model of `Torcalia` is inspired by `TORC` [[3](https://ieeexplore.ieee.org/document/6169554)], a C runtime library for task-based parallelism on heterogeneous clusters. `TORC` has been employed for a wide range of applications, including optimization, uncertainty quantification, and numerical differentiation. A high-level Python implementation, namely `torcpy` [[4](https://www.sciencedirect.com/science/article/pii/S2352711020300091)], has also been developed and primarily used in machine learning workflows.

    `Torcalia` combines the core principles of `TORC` with the programmability of `torcpy` while introducing a set of new features, including parallel algorithmic skeletons, task prioritization, dynamic worker management, and software-based DSM support, providing a robust AMT runtime system for Julia that can be adopted across a broad range of large-scale workloads.

## Where to Go Next

- To install `Torcalia` and run a first program, see [Installation](getting_started/installation.md) and [First Steps](getting_started/first_steps.md).
- To learn the features of `Torcalia`, start with [Tasks and Futures](manual/tasks.md) and continue with the other pages of the Manual.
- To write efficient applications, see [Performance Tips](performance.md).
- If something does not work as expected, see [Troubleshooting](troubleshooting.md).
- To look up a function or type, see the [API Reference](reference.md).

## Planned Features

- ✅ Improve the API documentation
- ⬜ Integrate support for GPUs (both `NVIDIA` and `AMD`) and other accelerators (**in progress**)
- ⬜ Implement automatic elastic resource management, dynamically scaling computational resources at runtime without user intervention
- ⬜ Implement fault-tolerance mechanisms
- ✅ Improve the work-stealing mechanism to optimize task redistribution across MPI nodes
- ⬜ Implement lifeline-based work stealing, so that idle MPI processes stop polling for work when none is available
