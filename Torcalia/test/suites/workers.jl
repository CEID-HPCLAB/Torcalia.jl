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
Tests for dynamic worker management: launching (`add_worker`) and removing (`remove_worker`) MPI processes at runtime.

MPI processes launched by `add_worker` execute this same file, join the runtime engine as workers,
and never execute the tests themselves (the tests run only on MPI rank 0).

Executed only with more than one initial MPI process.
"""

include("common.jl")

active_project()::String = something(Base.active_project(), "")
check_bounds_option()::Int = Int(Base.JLOptions().check_bounds)
num_nodes_seen()::Int = Torc.num_nodes()

counts(nodes, np) = [count(==(k), nodes) for k in 0:np-1]

run_torcalia_tests("workers") do
    np0 = Torc.num_nodes()
    nw = Torc.num_local_workers()

    @testset "launch one MPI process" begin
        Torc.add_worker(num_procs = 1)

        @test Torc.num_nodes() == np0 + 1
        @test Torc.num_workers() == (np0 + 1) * nw

        @test Torc.submit_wait(whereami; node = np0) == np0
        @test Torc.submit_wait(square, 9; node = np0, forced_node = true) == 81

        @test Torc.submit_wait(num_nodes_seen; node = np0) == np0 + 1

        @test Torc.submit_wait(active_project; node = np0) == active_project()
        @test Torc.submit_wait(check_bounds_option; node = np0) == check_bounds_option()

        ntasks = 4 * Torc.num_nodes() * nw
        fs = [Torc.submit(whereami) for _ in 1:ntasks]
        Torc.wait(fs)

        @test counts(Torc.result.(fs), Torc.num_nodes()) == fill(ntasks ÷ Torc.num_nodes(), Torc.num_nodes())
    end

    @testset "launch several MPI processes" begin
        Torc.add_worker(num_procs = 2)

        @test Torc.num_nodes() == np0 + 3
        @test [Torc.submit_wait(whereami; node = k) for k in 0:Torc.num_nodes()-1] == collect(0:Torc.num_nodes()-1)
    end

    @testset "remove MPI processes" begin
        with_logger(NullLogger()) do
            Torc.remove_worker(node_id = 0)
            Torc.remove_worker(node_id = np0 - 1)
        end

        @test Torc.num_nodes() == np0 + 3

        with_logger(NullLogger()) do
            Torc.remove_worker(node_id = Torc.num_nodes())
        end

        @test Torc.num_nodes() == np0 + 3

        with_logger(NullLogger()) do
            Torc.remove_worker(node_id = np0 + 2)
        end

        @test Torc.num_nodes() == np0 + 2
        @test [Torc.submit_wait(whereami; node = k) for k in 0:Torc.num_nodes()-1] == collect(0:Torc.num_nodes()-1)

        with_logger(NullLogger()) do
            Torc.remove_worker(node_id = np0)
        end

        @test Torc.num_nodes() == np0 + 1
        @test [Torc.submit_wait(whereami; node = k) for k in 0:Torc.num_nodes()-1] == collect(0:Torc.num_nodes()-1)

        fs = [Torc.submit(whereami) for _ in 1:(4 * Torc.num_nodes() * nw)]
        Torc.wait(fs)

        @test sort(unique(Torc.result.(fs))) == collect(0:Torc.num_nodes()-1)

        with_logger(NullLogger()) do
            Torc.remove_worker(node_id = np0)
        end

        @test Torc.num_nodes() == np0
    end
end