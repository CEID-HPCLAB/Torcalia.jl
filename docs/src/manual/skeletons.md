# Algorithmic Skeletons

!!! note
    The skeletons `map`, `filter`, and `reduce`, as well as `get` for asynchronous skeletons, are not exported, since their names coincide with functions of Julia's `Base` module. Call them with the module prefix, e.g., `Torcalia.map(...)`, or `Torc.map(...)` after `import Torcalia as Torc`.

```julia
map(func::Function, iterables...;
    chunksize::Union{Int, Nothing} = nothing,
    node::Int = -1, forced_node::Bool = false,
    priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
    args::Tuple = (), kwargs...)
```

Parallel version of Julia's built-in [`Base.map`](https://docs.julialang.org/en/v1/base/collections/#Base.map) function, applying `func` to each element of the input iterable or to the corresponding elements of multiple input iterables.

The `args` and `kwargs` parameters specify additional positional and keyword arguments, respectively, passed to `func` on each invocation.

Returns a `Vector` containing the results of applying `func` to the input iterables.

!!! note
    When multiple iterables are provided, `func` is applied to corresponding elements from each iterable, following the behavior of `Base.map`. For example, `map(f, [1, 2], [3, 4])` returns `[f(1, 3), f(2, 4)]`.

- `chunksize`: Specifies the number of elements processed by each task. If `chunksize` is not specified, the AMT runtime automatically determines the chunk size based on the number of available workers.

- `node`: Specifies the MPI rank to which the spawned tasks are assigned. If `node` is `-1` (the default), task placement is determined by the runtime's scheduling policy. Otherwise, all tasks are assigned to worker threads on the specified MPI process.

- `forced_node`: Determines whether tasks are pinned to the specified MPI process. If `true`, tasks remain assigned to that process and cannot be stolen by worker threads on other MPI processes. If `false` (the default), tasks may be stolen by workers on other MPI processes when work stealing is enabled.

- `priority`: Specifies the priority level of the tasks. Supported values are `TaskPriority.low` (the default), `TaskPriority.medium`, and `TaskPriority.high`.

!!! note
    For brevity, arguments that are documented in the `map` skeleton section and have the same functionality across the remaining algorithmic skeletons are not described again.

```julia
starmap(func::Function, iterable;
        chunksize::Union{Int, Nothing} = nothing,
        node::Int = -1, forced_node::Bool = false,
        priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
        args::Tuple = (), kwargs...)
```

Parallel version of Python's [`itertools.starmap`](https://docs.python.org/3/library/itertools.html#itertools.starmap), applying `func` to each element of the provided `iterable`, unpacking the elements of the iterable as separate arguments to `func`.

Returns a `Vector` containing the results of applying `func` to the elements of `iterable`.

!!! note
    Unlike `map`, which passes each element of the iterable to `func` as a single argument, `starmap` unpacks each element and passes its components as separate arguments. For example,

    `map(f, [(1, 2), (3, 4)])` returns `[f((1, 2)), f((3, 4))]`, whereas `starmap(f, [(1, 2), (3, 4)])` returns `[f(1, 2), f(3, 4)]`.

```julia
map_async(func::Function, iterables...;
          chunksize::Union{Int, Nothing} = nothing,
          node::Int = -1, forced_node::Bool = false,
          priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
          callback = nothing, args::Tuple = (), kwargs...)
```

Asynchronous version of `map`, applying `func` to each element of the input iterable or to the corresponding elements of multiple input iterables in parallel.

Returns an `AsyncResult` object that can be used to check the completion status of the tasks and retrieve their results.

The optional `callback` parameter specifies a function that is invoked once all tasks have completed. The callback receives the collected results as its argument.

!!! info "Important"
    Unlike `map`, which blocks until all spawned tasks have completed, `map_async` returns immediately with an `AsyncResult` object, allowing the calling thread to continue execution while the tasks run in the background.

```julia
starmap_async(func::Function, iterable;
              chunksize::Union{Int, Nothing} = nothing,
              node::Int = -1, forced_node::Bool = false,
              priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
              callback = nothing, args::Tuple = (), kwargs...)
```

Asynchronous version of `starmap`, applying `func` to each element of the provided `iterable` in parallel, unpacking the elements of the iterable as separate arguments to `func`.

Returns an `AsyncResult` object that can be used to check the completion status of the tasks and retrieve their results.

The optional `callback` parameter specifies a function that is invoked once all tasks have completed. The callback receives the collected results as its argument.

!!! info "Important"
    Unlike `starmap`, which blocks until all spawned tasks have completed, `starmap_async` returns immediately with an `AsyncResult` object, allowing the calling thread to continue execution while the tasks run in the background.

```julia
reduce(func::Function, data::AbstractArray;
       chunksize::Union{Int, Nothing} = nothing,
       direction::Symbol = :column, mode::String = "1d",
       node::Int = -1, forced_node::Bool = false,
       priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
       args::Tuple = (), kwargs...)
```

Parallel version of Julia's built-in [`Base.reduce`](https://docs.julialang.org/en/v1/base/collections/#Base.reduce-Tuple{Any,%20Any}) function, applying the given binary associative operation `func` to reduce the provided `data` along the specified `direction`.

The `data` argument can be either a `Vector` or a `Matrix`. The reduction operation depends on the input type and the values of `direction` and `mode`:

- `Vector`

  Reduces all elements of `data` to a single scalar. The `direction` and `mode` parameters do not affect the reduction.

- `Matrix`

  The `direction` parameter specifies the dimension along which the reduction is performed:

  - `:column` (default): Reduces each column across its rows.

  - `:row`: Reduces each row across its columns.

  The `mode` parameter determines the reduction output structure:

  - `"1d"` (default): Reduces each row or column to a single scalar, returning a `Vector` of reduced values.

  - `"2d"`: Performs a two-stage reduction, first along the specified direction and then over the resulting `Vector`, returning a single scalar. This mode requires `data` to be a `Matrix`.

Returns a scalar (e.g., `Int`, `Float64`) or a `Vector`, depending on the input type and the selected reduction mode.

!!! note
    The following examples illustrate the different reduction modes: `reduce(+, 1:3)` returns `6`, `reduce(+, [1 2 3; 4 5 6])` returns `[5, 7, 9]`, `reduce(+, [1 2 3; 4 5 6]; direction = :row)` returns `[6, 15]`, and `reduce(+, [1 2 3; 4 5 6]; mode = "2d")` returns `21`.

```julia
mapReduce(map_func::Function, reduce_func::Function, iterables...;
          chunksize::Union{Int, Nothing} = nothing,
          direction::Symbol = :column,
          mode::String = "1d", node::Int = -1,
          forced_node::Bool = false,
          priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
          args::Tuple = (), kwargs...)
```

Parallel version of Julia's built-in [`Base.mapreduce`](https://docs.julialang.org/en/v1/base/collections/#Base.mapreduce-Tuple{Any,%20Any,%20Any}) function. Combines the parallel `map` and `reduce` operations into a single algorithmic skeleton. It applies `map_func` to the elements of the input iterable or to the corresponding elements of multiple input iterables, then reduces the resulting values using `reduce_func`.

Returns the result of the reduction performed by `reduce_func` on the output elements of `map_func`.

!!! note
    For example, `mapReduce(f, g, [1, 2, 3])` computes `g(f(1), f(2), f(3))`.

```julia
filter(func::Function, iterables...;
       chunksize::Union{Int, Nothing} = nothing,
       node::Int = -1, forced_node::Bool = false,
       priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
       args::Tuple = (), kwargs...)
```

Parallel version of Julia's built-in [`Base.filter`](https://docs.julialang.org/en/v1/base/collections/#Base.filter) function, applying `func` to each element of the provided `iterables` and returning a `Vector` containing the elements of the input iterables for which `func` returns `true`.

!!! note
    For example, `filter(iseven, 1:8)` returns `[2, 4, 6, 8]`.

```julia
mapPairs(func::Function, xs::AbstractVector, ys::AbstractVector;
         chunksize::Union{Int, Nothing} = nothing,
         node::Int = -1, forced_node::Bool = false,
         priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
         args::Tuple = (), kwargs...)
```

Applies `func` in parallel to every pair of elements from `xs` and `ys`, covering their Cartesian product.

Returns a `Matrix` of size `length(xs) × length(ys)`, where the entry at position `(i, j)` contains the result of applying `func` to `xs[i]` and `ys[j]`.

!!! note
    For example, `mapPairs(+, [1, 2], [10, 20])` returns `[11 21; 12 22]`.

```julia
mapPairsReduce(map_func::Function, reduce_func::Function,
               xs::AbstractVector, ys::AbstractVector;
               chunksize::Union{Int, Nothing} = nothing,
               direction::Symbol = :column, mode::String = "1d",
               node::Int = -1, forced_node::Bool = false,
               priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
               args::Tuple = (), kwargs...)
```

Combines the parallel `mapPairs` and `reduce` operations into a single algorithmic skeleton. It applies `map_func` to every pair of elements in the Cartesian product of `xs` and `ys`, then reduces the resulting values using `reduce_func`.

Returns the result of the reduction performed by `reduce_func`.

!!! note
    For example, `mapPairsReduce(f, g, [1, 2], [3, 4])` computes `g(f(1, 3), f(1, 4), f(2, 3), f(2, 4))`.

```julia
scan(func::Function, data::AbstractVector;
     chunksize::Union{Int, Nothing} = nothing,
     mode::String = "inclusive", identity::Union{Any, Nothing} = nothing,
     node::Int = -1, forced_node::Bool = false,
     priority::Torcalia.TaskPriorityLevel = Torcalia.TaskPriority.low,
     args::Tuple = (), kwargs...)
```

Computes the prefix scan of `data` in parallel using the specified associative binary operation `func`.

The `identity` parameter specifies the identity element used for an exclusive scan. If `identity` is not specified, it defaults to `0`.

The `mode` parameter determines the type of scan:

- `"inclusive"` (default): Each output element includes the corresponding input element.

- `"exclusive"`: Each output element excludes the corresponding input element. The scan starts with the value specified by `identity`.

Returns a `Vector` containing the prefix scan results, with the same length as `data`.

!!! note
    For example, `scan(+, [1, 2, 3, 4], mode = "inclusive")` returns `[1, 3, 6, 10]`, whereas `scan(+, [1, 2, 3, 4], mode = "exclusive", identity = 0)` returns `[0, 1, 3, 6]`.

## Examples

`Torcalia` supports **seven** parallel algorithmic skeletons. By default, skeleton invocations include an implicit barrier that waits for all spawned tasks to complete, while the `map` and `starmap` skeletons additionally support asynchronous variants.

### Map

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

### Starmap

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

### Reduce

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

### MapReduce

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

### MapPairs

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

### MapPairsReduce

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

### Filter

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

### Scan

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
