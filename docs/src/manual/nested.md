# Nested Parallelism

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
