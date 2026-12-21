#=
 * ==================================================================================
 * Torcalia.jl — An MPI-based Runtime System for Asynchronous Task Parallelism in Julia
 * ==================================================================================
 * This file is part of Torcalia, an MPI-based runtime system for asynchronous
 * many task (AMT) parallelism in Julia across both shared and distributed memory
 * platforms, developed at the High Performance Computing Laboratory (HPCLAB)
 * at the Computer Engineering & Informatics Department (CEID),
 * University of Patras, Greece.
 *
 * Repository: https://github.com/CEID-HPCLAB/Torcalia.jl
 *
 * Authors: Argiris Sofotasios (CEID-HPCLAB)
 * License: MIT License — see the LICENSE file in the repository root.
 * ==================================================================================
=#

"""
Task-management tests: submission, synchronization, arguments, data dependencies,
nested parallelism, callbacks, and priorities.
"""

include("common.jl")

double(x::Int)::Int = 2x
square_of(f::Torc.Future)::Int = Torc.result(f)^2
add3(x::Torc.Future, y::Torc.Future, z::Torc.Future)::Int = Torc.result(x) + Torc.result(y) + Torc.result(z)
incr(f::Torc.Future)::Int = Torc.result(f) + 1
sum_futures(fs::Vector{Torc.Future})::Int = sum(Torc.result, fs)
kw_sum(a::Int, b::Int; c::Int = 0, d::Int = 0)::Int = a + b + c + d
dep_kw(; x::Torc.Future)::Int = Torc.result(x) * 10
ids()::Tuple{Int, Int, Int} = (Torc.node_id(), Torc.worker_local_id(), Torc.worker_id())

"""
    fib(n::Int)::Int

Computes the `n`-th Fibonacci number by recursively submitting tasks (nested parallelism).
Below a cutoff, the computation is performed sequentially to limit the number of tasks.
"""
function fib(n::Int)::Int
    n < 2 && return n
    n < 12 && return fib(n - 1) + fib(n - 2)
    
    a = Torc.submit(fib, n - 1)
    b = Torc.submit(fib, n - 2)
    
    Torc.wait([a, b])
    
    Torc.result(a) + Torc.result(b)
end

"""
    fan_out(k::Int)::Int

Submits `k` child tasks and waits for all of them with `wait()`.
"""
function fan_out(k::Int)::Int
    for i in 1:k
        Torc.submit(square, i)
    end
    
    done = Torc.wait(; return_completed = true)
    
    sum(Torc.result, done)
end

const CB_SUM = Threads.Atomic{Int}(0)
const CB_COUNT = Threads.Atomic{Int}(0)

cb_accumulate(y) = (Threads.atomic_add!(CB_SUM, Int(y)); Threads.atomic_add!(CB_COUNT, 1); nothing)

const CB_DONE = Set{Int}()
const CB_DONE_LOCK = ReentrantLock()

slow_cb_mark(y) = (sleep(0.2); lock(() -> push!(CB_DONE, y), CB_DONE_LOCK); nothing)
callback_done(f::Torc.Future)::Bool = lock(() -> Torc.result(f) in CB_DONE, CB_DONE_LOCK)

next_result(f::Torc.Future)::Int = Torc.result(f) + 1

slow_square(x::Int)::Int = (Libc.systemsleep(0.3); x^2)

"""
    submit_pairs(n::Int)::Vector{WeakRef}

Submits `n` pairs of tasks, the second depending on the first, and returns weak references to their descriptors.
"""
@noinline function submit_pairs(n::Int)::Vector{WeakRef}
    refs = WeakRef[]

    for k in 1:n
        a = Torc.submit(square, k)
        b = Torc.submit(next_result, a)
        
        push!(refs, WeakRef(a.desc), WeakRef(b.desc))
    end

    refs
end

"""
    submit_dependents(f::Torc.Future, n::Int)::Vector{WeakRef}

Submits `n` tasks that depend on `f` and returns weak references to their descriptors.

`@noinline` keeps the `Future`s in this function's own frame, so that they are not left in a frame of the caller.
"""
@noinline function submit_dependents(f::Torc.Future, n::Int)::Vector{WeakRef}
    fs = [Torc.submit(next_result, f) for _ in 1:n]
    
    [WeakRef(g.desc) for g in fs]
end

"""
    submit_and_wait_each(n::Int)::Vector{WeakRef}

Submits `n` tasks, waits for them with `wait(tasks)`, and returns weak references to their descriptors.
"""
@noinline function submit_and_wait_each(n::Int)::Vector{WeakRef}
    fs = [Torc.submit(square, k) for k in 1:n]
    
    Torc.wait(fs)
    
    [WeakRef(f.desc) for f in fs]
end

const CHILD_REFS = WeakRef[]

"""
    spawn_and_wait(n::Int)::Int

Submits `n` child tasks (spread over all processes by the default policy), keeps only weak references to their descriptors, 
and waits for all of them.
"""
function spawn_and_wait(n::Int)::Int
    fs = [Torc.submit(square, i) for i in 1:n]
    append!(CHILD_REFS, [WeakRef(f.desc) for f in fs])
    
    Torc.wait(fs)
    
    sum(Torc.result, fs)
end

const ORDER = Symbol[]
const ORDER_LOCK = ReentrantLock()

log_priority(p::Symbol) = (lock(() -> push!(ORDER, p), ORDER_LOCK); p)

run_torcalia_tests("tasks") do
    np = Torc.num_nodes()
    nw = Torc.num_local_workers()

    @testset "runtime queries" begin
        @test Torc.node_id() == 0
        @test np >= 1
        @test Torc.num_workers() == np * nw
        
        @test Torc.worker_local_id() == 1
        @test Torc.worker_id() == 1
        
        @test nw == (np > 1 ? Threads.nthreads() - 1 : Threads.nthreads())
    end

    @testset "submit / wait / result" begin
        f = Torc.submit(square, 7)
        
        @test f isa Torc.Future
        @test Torc.wait(f) === nothing
        @test Torc.result(f) == 49

        fs = [Torc.submit(square, i) for i in 1:50]
        Torc.wait(fs)
        
        @test Torc.result.(fs) == (1:50) .^ 2

        @test Torc.submit_wait(square, 12) == 144
        @test Torc.submit_wait(kw_sum, 1, 2; c = 3, d = 4) == 10
    end

    @testset "result of a task that has not completed" begin
        f = Torc.submit(() -> (sleep(0.3); 42); node = 0, forced_node = true)

        @test f.desc[:out] isa Torc.runtime.NoResult
        @test Torc.result(f) == 42

        g = Torc.submit(() -> nothing; node = 0, forced_node = true)

        @test Torc.result(g) === nothing
    end

    @testset "wait() for all child tasks" begin
        fs = [Torc.submit(square, i) for i in 1:20]
        
        @test Torc.wait() === nothing
        @test Torc.result.(fs) == (1:20) .^ 2

        f = Torc.submit(square, 3)
        done = Torc.wait(f; return_completed = true)
        
        @test length(done) == 1 && only(done) === f

        @test Torc.submit_wait(fan_out, 10) == sum((1:10) .^ 2)
    end

    @testset "positional and keyword arguments" begin
        fs = Torc.Future[]
        
        for i in 1:4, j in 1:3
            push!(fs, Torc.submit(kw_sum, i, j; c = 10i, d = 5j))
        end
        
        Torc.wait(fs)
        
        k = 0
        
        for i in 1:4, j in 1:3
            k += 1
            
            @test Torc.input(fs[k]) == (i, j)
            @test Torc.kw_input(fs[k])[:c] == 10i
            @test Torc.kw_input(fs[k])[:d] == 5j
            @test Torc.result(fs[k]) == i + j + 10i + 5j
        end
    end

    @testset "data dependencies (task DAG)" begin
        a = Torc.submit(double, 5)
        b = Torc.submit(square_of, a)
        c = Torc.submit(double, 5 - 3)
        d = Torc.submit(add3, a, b, c)
        
        Torc.wait(d)
        
        @test Torc.result(d) == 114

        prev = Torc.submit(double, 0)
        
        for _ in 1:30
            prev = Torc.submit(incr, prev)
        end
        
        Torc.wait(prev)
        
        @test Torc.result(prev) == 30

        leaves = Torc.Future[Torc.submit(square, i) for i in 1:8]
        total = Torc.submit(sum_futures, leaves)
        kwdep = Torc.submit(dep_kw; x = leaves[3])
        
        Torc.wait([total, kwdep])
        
        @test Torc.result(total) == sum((1:8) .^ 2)
        @test Torc.result(kwdep) == 90
    end

    @testset "nested parallelism" begin
        @test fib(20) == 6765
        @test Torc.submit_wait(fib, 18) == 2584
    end

    @testset "worker identifiers inside tasks" begin
        fs = [Torc.submit(ids) for _ in 1:(4 * np * nw)]
        
        Torc.wait(fs)
        
        for (node, local_id, global_id) in Torc.result.(fs)
            @test 0 <= node < np
            @test 1 <= local_id <= nw
            @test global_id == node * nw + local_id
        end
    end

    @testset "callbacks" begin
        for async in (false, true)
            CB_SUM[] = 0; CB_COUNT[] = 0
            
            fs = [Torc.submit(square, i; callback = cb_accumulate, async_callback = async) for i in 1:20]
            
            Torc.wait(fs)
            
            Torc.wait()
            
            @test CB_COUNT[] == 20
            @test CB_SUM[] == sum((1:20) .^ 2)
            @test Torc.result.(fs) == (1:20) .^ 2
        end

        CB_SUM[] = 0; CB_COUNT[] = 0
        
        fs = [Torc.submit(square, i; callback = cb_accumulate) for i in 1:10]
        Torc.wait(fs)
        
        more = [Torc.submit(square, i) for i in 1:5]
        Torc.wait(more)
        
        @test Torc.result.(more) == (1:5) .^ 2
        
        done = Torc.wait(; return_completed = true)
        
        @test all(f -> f isa Torc.Future, done)
        @test !any(f -> any(d -> d === f, done), vcat(fs, more))
        @test CB_COUNT[] == 10 && CB_SUM[] == sum((1:10) .^ 2)
    end

    if np > 1
        @testset "synchronous callbacks of remote tasks" begin
            empty!(CB_DONE)

            fs = [Torc.submit(square, i; node = np - 1, forced_node = true, callback = slow_cb_mark, async_callback = false) for i in 1:8]
            deps = [Torc.submit(callback_done, f; node = 0, forced_node = true) for f in fs]
            
            Torc.wait()

            @test length(CB_DONE) == 8
            @test all(Torc.result.(deps))
        end
    end

    @testset "duplicate tasks in wait" begin
        f = Torc.submit(square, 4)
        
        done = @test_logs (:warn, r"Duplicate task") match_mode=:any Torc.wait([f, f]; return_completed = true)
        
        @test Torc.result(f) == 16
        @test all(d -> d === f, done)
    end

    @testset "task priorities" begin
        P = Torc.TaskPriority
        prios = repeat([P.low, P.medium, P.high], 6)
        
        empty!(ORDER)
        
        fs = [Torc.submit(log_priority, p.level; priority = p) for p in prios]
        
        Torc.wait(fs)
        
        @test Torc.result.(fs) == [p.level for p in prios]

        if np == 1 && nw == 1
            @test ORDER == vcat(fill(:high, 6), fill(:medium, 6), fill(:low, 6))
        end
    end

    @testset "task descriptor construction" begin
        RT = Torc.runtime
        parent = RT._torcalia_tls_get_curr_task()

        mk() = RT.create_task(square, nothing, true, true, false, Torc.TaskPriority.low, 3; k = 1)

        t = mk()
        
        Threads.atomic_sub!(parent[:deps], UInt(1))

        @test t[:level] isa UInt && t[:level] == min(parent[:level] + 1, RT.config.TORCALIA_QUEUE_LEVELS)
        @test t[:forced_node] === false && t[:counted] === true && t[:state] == RT.pending
        @test t[:args] == (3,) && values(t[:kwargs]) == (k = 1,)
        @test t[:deps][] == 0 && isempty(t[:completed]) && isempty(t[:dependent])
        @test t[:parent] === parent

        bytes = minimum(1:5) do _
            b = @allocated mk()
            Threads.atomic_sub!(parent[:deps], UInt(1))
            b
        end
        
        @test bytes < 3_000
    end

    @testset "completed tasks are released" begin
        RT = Torc.runtime

        empty!(CHILD_REFS)
        
        f = Torc.submit(spawn_and_wait, 20; node = 0, forced_node = true) 
        Torc.wait(f)
        
        @test Torc.result(f) == sum((1:20) .^ 2)
        @test isempty(f.desc[:completed])

        GC.gc(true); GC.gc(true)
        
        @test length(CHILD_REFS) == 20
        @test count(w -> w.value !== nothing, CHILD_REFS) <= Threads.nthreads()

        fs = [Torc.submit(square, i; node = k % np) for (k, i) in enumerate(1:4np)]
        Torc.wait(fs)
        
        @test Torc.result.(fs) == (1:4np) .^ 2
        @test isempty(RT.torcalia_remote_tasks)

        gs = [Torc.submit(square, i) for i in 1:10]
        done = Torc.wait(; return_completed = true)
        
        @test all(g -> any(d -> d === g, done), gs)

        hs = [Torc.submit(square, i) for i in 1:5]
        newer = Torc.wait(; return_completed = true)
        
        @test length(newer) == 5 && all(h -> any(d -> d === h, newer), hs)
        @test isempty(Torc.wait(; return_completed = true))
    end

    @testset "memory does not grow with `wait(tasks)` and skeletons" begin
        # Tasks waited for with `wait(tasks)` are no longer kept alive by their parent once the program drops them
        refs = submit_and_wait_each(200)
        
        GC.gc(true); GC.gc(true)
        
        @test count(w -> w.value !== nothing, refs) <= 8

        # Live heap after GC is stable over repeated rounds of `wait(tasks)` and of a skeleton
        round_wait!() = (Torc.wait([Torc.submit(square, k) for k in 1:4_000]); GC.gc(true); GC.gc(true))
        round_map!() = (Torc.map(square, 1:4_000; chunksize = 1); GC.gc(true); GC.gc(true))

        for round! in (round_wait!, round_map!)
            round!(); before = Base.gc_live_bytes()
            round!(); round!(); round!()
            
            @test (Base.gc_live_bytes() - before) / (3 * 4_000) < 100   # bytes per task; it was ~1,500 before the fix
        end
    end

    @testset "memory does not grow with the number of tasks (issue #7)" begin
        refs = submit_pairs(200)
        
        Torc.wait()
        
        GC.gc(true); GC.gc(true)

        @test count(w -> w.value !== nothing, refs) <= 8

        round!() = (for k in 1:2:4_000; Torc.submit(next_result, Torc.submit(square, k)); end; Torc.wait(); GC.gc(true); GC.gc(true))
        
        round!(); before = Base.gc_live_bytes()
        round!(); round!(); round!()
        
        @test (Base.gc_live_bytes() - before) / (3 * 4_000) < 100

        slow = Torc.submit(slow_square, 3)
        drefs = submit_dependents(slow, 50)
        
        Torc.wait()
        
        GC.gc(true); GC.gc(true)

        @test Torc.result(slow) == 9
        @test isempty(slow.desc[:dependent])
        @test count(w -> w.value !== nothing, drefs) <= 8
    end

    @testset "invalid arguments" begin
        with_logger(NullLogger()) do
            @test_throws ArgumentError Torc.submit(square, 1; node = np)
            @test_throws ArgumentError Torc.submit(square, 1; node = -2)
        end
    end
end