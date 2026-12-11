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
Tests for the distributed features of the runtime: task placement, scheduling policies,
work stealing, the SPMD execution model, MPI interoperability, and MPI shared-memory windows.

Most checks are meaningful with more than one MPI process, but every check must also hold on a single process.
"""

include("common.jl")

using MPI

const RT = Torc.runtime

last_node()::Int = Torc.num_nodes() - 1
pick_node(k::Int)::Int = k % Torc.num_nodes()
bad_policy()::Int = 1_000

allreduce_rank() = MPI.Allreduce(Torc.node_id() + 1, +, MPI.COMM_WORLD)
current_policy() = Torc.get_scheduling_policy()
stealing_status() = Torc.is_stealing_enabled()

function shw_update!(idx::Int; A)
    A[idx] += 5idx
    
    Torc.node_id()
end


spmd_nodes() = sort([Torc.result(f) for f in Torc.spmd(whereami)])
spmd_allreduce() = [Torc.result(f) for f in Torc.spmd(allreduce_rank)]

counts(nodes, np) = [count(==(k), nodes) for k in 0:np-1]

run_torcalia_tests("distributed") do
    np = Torc.num_nodes()
    nw = Torc.num_local_workers()

    @testset "explicit task placement" begin
        for k in 0:np-1
            @test Torc.submit_wait(whereami; node = k) == k
            @test Torc.submit_wait(whereami; node = k, forced_node = true) == k
        end
    end

    @testset "per-task distribution policies" begin
        @test Torc.submit_wait(whereami; distribution_policy = last_node) == np - 1
        @test all(k -> Torc.submit_wait(whereami; distribution_policy = (pick_node, k)) == k % np, 0:2np)
        @test Torc.submit_wait(whereami; distribution_policy = :LOCAL) == 0

        node = @test_logs (:warn, r"invalid value") match_mode=:any Torc.submit_wait(whereami; distribution_policy = bad_policy)
        
        @test 0 <= node < np
    end

    @testset "scheduling policies" begin
        ntasks = 4 * np * nw

        Torc.set_scheduling_policy(:ROUND_ROBIN)
        
        @test Torc.get_scheduling_policy() == RT.ROUND_ROBIN
        @test all(==(RT.ROUND_ROBIN), [Torc.submit_wait(current_policy; node = k) for k in 0:np-1])
        
        fs = [Torc.submit(whereami) for _ in 1:ntasks]
        Torc.wait(fs)
        
        @test counts(Torc.result.(fs), np) == fill(ntasks ÷ np, np)

        Torc.set_scheduling_policy(:LOCAL)
        
        @test Torc.get_scheduling_policy() == RT.LOCAL
        
        fs = [Torc.submit(whereami) for _ in 1:ntasks]
        Torc.wait(fs)
        
        @test all(==(0), Torc.result.(fs))

        Torc.set_scheduling_policy(:RANDOM)
        
        @test Torc.get_scheduling_policy() == RT.RANDOM
        
        fs = [Torc.submit(whereami) for _ in 1:ntasks]
        Torc.wait(fs)
        
        @test all(k -> 0 <= k < np, Torc.result.(fs))

        weights = collect(1:np)
        Torc.set_scheduling_policy(:WRR, weights)
        
        @test Torc.get_scheduling_policy() == RT.WRR
        
        ntasks_wrr = 5 * sum(weights)
        fs = [Torc.submit(whereami) for _ in 1:ntasks_wrr]
        Torc.wait(fs)
        
        @test counts(Torc.result.(fs), np) == 5 .* weights

        @test_logs (:warn, r"falling back to Round-Robin") match_mode=:any Torc.set_scheduling_policy(:WRR)
        @test Torc.get_scheduling_policy() == RT.ROUND_ROBIN
        
        @test_logs (:warn, r"falling back to Round-Robin") match_mode=:any Torc.set_scheduling_policy(:WRR, ones(Int, np + 1))
        @test Torc.get_scheduling_policy() == RT.ROUND_ROBIN

        RT._set_policy(RT.WRR, Int[])
        
        nw = Int(RT.TORCALIA_NUM_WORKERS[])
        fs = @test_logs (:warn, r"requires weights") match_mode=:any [Torc.submit(whereami) for _ in 1:(np * nw)]
        Torc.wait(fs)
        
        @test counts(Torc.result.(fs), np) == fill(nw, np)

        Torc.set_scheduling_policy(:ROUND_ROBIN)
    end

    @testset "SPMD execution model" begin
        @test Torc.submit_wait(spmd_nodes; node = 0) == collect(0:np-1)

        res = Torc.submit_wait(spmd_allreduce; node = 0)
        
        @test length(res) == np
        @test all(==(np * (np + 1) ÷ 2), res)
    end

    @testset "work stealing" begin
        @test !Torc.is_stealing_enabled()
        
        Torc.enable_stealing()
        
        @test Torc.is_stealing_enabled()
        @test all([Torc.submit_wait(stealing_status; node = k, forced_node = true) for k in 0:np-1])

        fs = [Torc.submit(sleepy_whereami, 0.02; node = 0, forced_node = true) for _ in 1:16]
        Torc.wait(fs)
        
        @test all(==(0), Torc.result.(fs))

        fs = [Torc.submit(sleepy_whereami, 0.1; node = 0) for _ in 1:24]
        Torc.wait(fs)
        
        nodes = Torc.result.(fs)
        
        @test all(k -> 0 <= k < np, nodes)
        
        if np > 1
            @test any(!=(0), nodes)
        end

        Torc.disable_stealing()
        
        @test !Torc.is_stealing_enabled()
        @test !any([Torc.submit_wait(stealing_status; node = k, forced_node = true) for k in 0:np-1])

        fs = [Torc.submit(sleepy_whereami, 0.01; node = 0) for _ in 1:8]
        Torc.wait(fs)
        
        @test all(==(0), Torc.result.(fs))
    end

    @testset "MPI shared-memory windows" begin
        A = Torc.shw_alloc((np,), Int)
        
        @test size(A) == (np,)
        
        A .= 100 .* (0:np-1)
        
        fs = [Torc.submit(shw_update!, i; A = A, node = i - 1) for i in 1:np]
        Torc.wait(fs)
        
        @test Torc.result.(fs) == collect(0:np-1)
        
        @test A == [100 * (i - 1) + 5i for i in 1:np]
    end
end