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
Unit tests for components that do not require the runtime engine to be launched.

Executed on a single MPI process.
"""

using Test
using Logging

using MPI

import Torcalia as Torc

const RT = Torc.runtime
RT._mpi_init()

struct PlainArgs; a::Vector{Float64}; n::Int; end
struct FutureArgs; f::Torc.Future; end
struct AnyArgs; x::Any; end
mutable struct ListNode; next::Union{ListNode, Nothing}; v::Float64; end

@testset "Torcalia unit tests" begin

    @testset "public API" begin
        for name in (:add_worker, :filter, :get, :gettime, :init, :input, :kw_input, :map, :mapReduce,
                     :mapPairs, :mapPairsReduce, :map_async, :ready, :reduce, :remove_worker, :result,
                     :scan, :set_logger_level, :shw_alloc, :spmd, :starmap, :starmap_async, :submit,
                     :submit_wait, :Future, :TaskPriority, :TaskPriorityLevel)
            @test isdefined(Torc, name)
        end

        for name in (:node_id, :num_nodes, :num_local_workers, :num_workers, :worker_local_id, :worker_id,
                     :enable_stealing, :disable_stealing, :is_stealing_enabled,
                     :set_scheduling_policy, :get_scheduling_policy, :argo_init, :argo_barrier, :pdsm_alloc)
            @test isdefined(Torc, name)
        end
    end

    @testset "runtime context (single process)" begin
        @test Torc.node_id() == 0
        @test Torc.num_nodes() == 1
        
        @test Torc.num_local_workers() == Threads.nthreads()
        @test Torc.num_workers() == Threads.nthreads()
        @test RT.TORCALIA_USE_MANAGER[] == false
        @test length(RT.torcalia_queue) == RT.config.TORCALIA_QUEUE_LEVELS
    end

    @testset "configuration constants" begin
        cfg = RT.config
        
        @test cfg.TORCALIA_MANAGER_TAG != cfg.TORCALIA_STEAL_RESPONSE_TAG
        @test cfg.TORCALIA_TASK_YIELDTIME > 0
        @test cfg.TORCALIA_QUEUE_LEVELS >= 1
    end

    @testset "task priorities" begin
        P = Torc.TaskPriority
        
        @test P.low isa Torc.TaskPriorityLevel
        @test (P.low.level, P.medium.level, P.high.level) == (:low, :medium, :high)
        @test P.low.val < P.medium.val < P.high.val
    end

    @testset "ConcurrentPriorityQueue" begin
        q = RT.ConcurrentPriorityQueue{String}()
        
        @test isempty(q)
        @test RT._maybepopfirst!(q) === nothing

        push!(q, "low", UInt(1)); push!(q, "high", UInt(3)); push!(q, "medium", UInt(2))
        
        @test !isempty(q)
        @test something(RT._maybepopfirst!(q)) == "high"
        @test something(RT._maybepopfirst!(q)) == "medium"
        @test something(RT._maybepopfirst!(q)) == "low"
        @test isempty(q)

        n = 2_000
        q = RT.ConcurrentPriorityQueue{Int}()
        
        Threads.@threads for i in 1:n
            push!(q, i, UInt(i % 3 + 1))
        end

        popped = Threads.Atomic{Int}(0)
        seen = zeros(Int, n)
        
        Threads.@threads for _ in 1:Threads.nthreads()
            while (item = RT._maybepopfirst!(q)) !== nothing
                seen[something(item)] += 1
                Threads.atomic_add!(popped, 1)
            end
        end
        
        @test popped[] == n
        @test all(==(1), seen)
        @test isempty(q)

        q = RT.ConcurrentPriorityQueue{String}()
        
        foreach(x -> push!(q, x, UInt(2)), ["a", "b", "c"]); push!(q, "high", UInt(3)); push!(q, "d", UInt(2))
        
        @test [something(RT._maybepopfirst!(q)) for _ in 1:5] == ["high", "a", "b", "c", "d"]

        q = RT.ConcurrentPriorityQueue{Dict{Symbol, Any}}()
        task = Dict{Symbol, Any}(:id => 1, :dependent => Any[])
        
        push!(q, task, UInt(3)); push!(task[:dependent], :other)
        
        @test something(RT._maybepopfirst!(q)) === task
        @test isempty(q)
        @test isempty(q.items)
    end

    @testset "empty polling: no allocation, no lock" begin
        q = RT.ConcurrentPriorityQueue{Int}()

        lock(q.lock)
        t = Threads.@spawn (RT._maybepopfirst!(q), isempty(q))
        @test timedwait(() -> istaskdone(t), 5.0) == :ok
        unlock(q.lock)
        @test fetch(t) == (nothing, true)

        push!(q, 7, UInt(2))
        @test q.size[] == 1 && !isempty(q)
        @test something(RT._maybepopfirst!(q)) == 7
        @test q.size[] == 0 && isempty(q)

        RT.dequeue(); RT.dequeue_steal()
        @test RT.dequeue() === RT.NO_TASK
        @test RT.dequeue_steal() === RT.NO_TASK
        @test (@allocated RT.dequeue()) == 0
        @test (@allocated RT.dequeue_steal()) == 0
        @test isempty(RT.NO_TASK)
        @test !RT._is_task(RT.NO_TASK) && RT._is_task(nothing) && RT._is_task(Dict{Symbol, Any}(:f => identity))
    end

    @testset "work stealing: victims, matched receive, coarsest task" begin
        for num_procs in 2:6, rank in 0:num_procs - 1, start in 0:num_procs - 2
            victims = [RT._victim(rank, num_procs, start, i) for i in 0:num_procs - 2]
            
            @test sort(victims) == [k for k in 0:num_procs - 1 if k != rank]
        end
        
        @test length(Set(RT._victim(0, 8, start, 0) for start in 0:6)) == 7

        @test RT._try_recv(MPI.COMM_SELF, 0, 77) == (false, nothing)
        
        req = MPI.isend(Dict(:type => "nowork"), MPI.COMM_SELF; dest = 0, tag = 77)
        
        received, obj = false, nothing
        
        while !received
            received, obj = RT._try_recv(MPI.COMM_SELF, 0, 77)
        end
        
        MPI.Wait(req)
        
        @test obj == Dict(:type => "nowork")
        @test RT._try_recv(MPI.COMM_SELF, 0, 77) == (false, nothing)

        mk(level, pinned) = Dict{Symbol, Any}(:level => UInt(level), :forced_node => pinned, :priority => Torc.TaskPriority.low)
        
        inner, outer, pinned = mk(5, false), mk(2, false), mk(1, true)
        
        RT.enqueue(UInt(5), inner); RT.enqueue(UInt(2), outer); RT.enqueue(UInt(1), pinned)
        
        @test RT.dequeue_steal() === outer
        @test RT.dequeue_steal() === inner
        @test RT.dequeue_steal() === RT.NO_TASK
        @test RT.dequeue() === pinned
        @test RT.dequeue() === RT.NO_TASK
    end

    @testset "work stealing: half of the stealable tasks per request" begin
        mk(level) = Dict{Symbol, Any}(:level => UInt(level), :forced_node => false, :priority => Torc.TaskPriority.low)
        drain() = (n = 0; while RT.dequeue() !== RT.NO_TASK; n += 1; end; n)

        @test isempty(RT._take_for_thief(8))

        ts = [mk(l) for l in (4, 1, 3, 2, 5)]
        foreach(t -> RT.enqueue(t[:level], t), ts)
        
        given = RT._take_for_thief(8)
        
        @test [t[:level] for t in given] == [1, 2]
        @test drain() == 3

        RT.enqueue(UInt(3), mk(3))
        
        @test length(RT._take_for_thief(8)) == 1
        @test drain() == 0

        foreach(l -> RT.enqueue(UInt(l), mk(l)), repeat(1:5, 4))
        
        @test length(RT._take_for_thief(3)) == 3
        @test drain() == 17

        RT.enqueue(UInt(1), nothing); RT.enqueue(UInt(2), mk(2))
        
        @test isempty(RT._take_for_thief(8))
        @test RT.dequeue() === nothing
        @test RT.dequeue()[:level] == 2
        @test RT.dequeue() === RT.NO_TASK
    end

    @testset "distribution policy parsing" begin
        @test RT._parse_policy("ROUND_ROBIN") == RT.ROUND_ROBIN
        @test RT._parse_policy("  local ")    == RT.LOCAL
        @test RT._parse_policy("random")      == RT.RANDOM
        @test RT._parse_policy(:WRR)          == RT.WRR
        @test RT._parse_policy(:LOCAL)        == RT.LOCAL

        @test (@test_logs (:warn, r"Invalid task distribution policy") RT._parse_policy("FIFO")) == RT.ROUND_ROBIN
        @test (@test_logs (:warn, r"Invalid task distribution policy") RT._parse_policy(:nope)) == RT.ROUND_ROBIN

        @test Torc.get_scheduling_policy() == RT.ROUND_ROBIN

        RT._set_policy(RT.WRR, [1, 2, 3])
        
        @test RT.TORCALIA_DISTRIBUTION_POLICY[] == RT.WRR
        @test RT.node_weights[] == [1, 2, 3]
        @test RT.node_weights_cumsum[] == [1, 3, 6]
        
        RT._set_policy(RT.ROUND_ROBIN, nothing)
        
        @test Torc.get_scheduling_policy() == RT.ROUND_ROBIN
    end

    @testset "task assignment (single process)" begin
        for policy in (RT.ROUND_ROBIN, RT.LOCAL, RT.RANDOM)
            @test all(_ -> RT._assign_task(policy) == 0, 1:10)
        end
        
        @test RT._assign_task(() -> 0) == 0
        @test RT._assign_task((x -> x - 1, 1)) == 0

        @test (@test_logs (:warn, r"invalid value") RT._assign_task(() -> 42)) == 0
        @test (@test_logs (:warn, r"not a function") RT._assign_task((42, 1))) == 0
        @test (@test_logs (:warn, r"threw an exception") RT._assign_task((x -> error("boom"), 1))) == 0
    end

    @testset "work stealing flag" begin
        @test Torc.is_stealing_enabled() == false
    end

    @testset "Future accessors" begin
        f = Torc.Future(Dict{Symbol, Any}(:args => (1, 2), :kwargs => (c = 3,), :out => 42))
        
        @test Torc.input(f) == (1, 2)
        @test Torc.kw_input(f) == (c = 3,)
        @test Torc.result(f) == 42
    end

    @testset "timing statistics" begin
        t1 = Torc.gettime(); sleep(0.01); t2 = Torc.gettime()
        
        @test t1 isa Float64
        @test t2 - t1 >= 0.009

        RT._agg_time_stats()
        
        Threads.@threads :static for (p, e) in [(10, 1), (20, 2), (30, 3), (40, 4)]
            RT._capture_time_stats(UInt(100), UInt(100 + p), UInt(100 + p + e))
        end
        
        (psum, pcnt), (esum, ecnt) = RT._agg_time_stats()
        
        @test (psum, pcnt) == (100, 4)
        @test (esum, ecnt) == (10, 4)
        @test RT._agg_time_stats() == ((0, 0), (0, 0))
        @test length(RT.torcalia_time_stats) == RT.TIME_STATS_STRIDE * Threads.nthreads()

        RT._capture_time_stats(UInt(1), UInt(2), UInt(3))
        
        @test (@allocated RT._capture_time_stats(UInt(1), UInt(2), UInt(3))) == 0
    end

    @testset "logger" begin
        Torc.set_logger_level(Logging.Warn)
        @test RT.logger.TORC_LOGGER[].min_level == Logging.Warn
        
        Torc.set_logger_level(Logging.Debug)
        @test RT.logger.TORC_LOGGER[].min_level == Logging.Debug
    end

    @testset "invalid node in submit" begin
        with_logger(NullLogger()) do
            @test_throws ArgumentError Torc.submit(identity, 1; node = 7)
            @test_throws ArgumentError Torc.submit(identity, 1; node = -5)
        end
    end

    @testset "dependency scan pruning" begin
        for T in (Matrix{Float64}, Vector{Vector{Int}}, Vector{String}, Dict{Symbol, Float64},
                  Tuple{Matrix{Float64}, Int}, Vector{Union{Nothing, Float64}}, PlainArgs, ListNode)
            @test !RT._may_hold_future(T)
        end

        for T in (Torc.Future, Vector{Torc.Future}, Vector{Any}, Dict{Symbol, Any}, Tuple{Int, Torc.Future},
                  Vector{Union{Nothing, Torc.Future}}, FutureArgs, AnyArgs)
            @test RT._may_hold_future(T)
        end
    end

    @testset "idle worker that finds a task before sleeping wakes another worker" begin
        if length(RT.torcalia_worker_state) >= 2
            tls_id = RT._torcalia_tls_get_id(); blocktime = RT.TORCALIA_BLOCKTIME_NS[]
            RT._torcalia_tls_set_id(1); RT.TORCALIA_BLOCKTIME_NS[] = 0

            Threads.atomic_xchg!(RT.torcalia_worker_state[2], RT.WORKER_SLEEPING)
            Threads.atomic_xchg!(RT.torcalia_sleeping, 1)

            tasks = [Dict{Symbol, Any}(:id => i) for i in 1:2]; arrived = false
            arrive = () -> (arrived || (foreach(t -> push!(RT.torcalia_queue[1], t), tasks); arrived = true); false)

            try
                @test RT._idle_wait(arrive) === tasks[1]

                @test RT.torcalia_worker_state[2][] == RT.WORKER_ACTIVE
                @test RT.torcalia_sleeping[] == 0
                @test RT.dequeue() === tasks[2]
            finally
                while RT.dequeue() !== RT.NO_TASK end
                
                Threads.atomic_xchg!(RT.torcalia_worker_state[2], RT.WORKER_ACTIVE); Threads.atomic_xchg!(RT.torcalia_sleeping, 0)
                reset(RT.torcalia_worker_event[2])
                
                RT._torcalia_tls_set_id(tls_id); RT.TORCALIA_BLOCKTIME_NS[] = blocktime
            end
        end
    end

    @testset "pinned task put back while serving a stealing request wakes a worker" begin
        if length(RT.torcalia_worker_state) >= 2
            Threads.atomic_xchg!(RT.torcalia_worker_state[2], RT.WORKER_SLEEPING)
            Threads.atomic_xchg!(RT.torcalia_sleeping, 1)

            task = Dict{Symbol, Any}(:forced_node => true, :priority => Torc.TaskPriority.high, :level => UInt(1))
            push!(RT.torcalia_priority_queue, task, task[:priority].val)

            try
                @test RT.dequeue_steal() === RT.NO_TASK

                @test RT.torcalia_worker_state[2][] == RT.WORKER_ACTIVE
                @test RT.torcalia_sleeping[] == 0
                @test RT.dequeue() === task
            finally
                while RT.dequeue() !== RT.NO_TASK end

                Threads.atomic_xchg!(RT.torcalia_worker_state[2], RT.WORKER_ACTIVE); Threads.atomic_xchg!(RT.torcalia_sleeping, 0)
                reset(RT.torcalia_worker_event[2])
            end
        end
    end
end