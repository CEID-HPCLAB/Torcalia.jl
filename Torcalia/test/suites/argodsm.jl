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
Tests for the ArgoDSM integration: distributed shared memory (DSM) regions allocated with `pdsm_alloc`
and accessed from tasks on every MPI node.

Requires the ArgoDSM library (see `ArgoDSM/build.sh`) and more than one MPI process.
"""

include("common.jl")

function write_rank(A::Vector{Int})
    rank = Torc.node_id(); A[rank + 1] = rank
    Torc.argo_barrier(1)
end

function partial_sum(A::Vector{Int}, B::Vector{Int})
    rank = Torc.node_id(); B[rank + 1] = sum(A[4rank+1:4rank+4])
    Torc.argo_barrier(1)
end

function scale!(X::Vector{Float64}, k::Float64)
    rank = Torc.node_id(); X[rank + 1] *= k
    Torc.argo_barrier(1)
end

struct DsmBox
    a::Vector{Int}
end

function write_rank_into(x)
    rank = Torc.node_id(); x[rank + 1] = rank
    Torc.argo_barrier(1)
end

write_rank_dict(d::Dict) = write_rank_into(d[:a])
write_rank_box(b::DsmBox) = write_rank_into(b.a)

Torc.argo_init(1024 * 1024, 4 * 1024)

run_torcalia_tests("argodsm") do
    np = Torc.num_nodes()

    @testset "argo_init is idempotent" begin
        @test (Torc.argo_init(1024 * 1024, 4 * 1024); true)
    end

    @testset "pdsm_alloc" begin
        A = Torc.pdsm_alloc(np, Int)

        @test A isa Vector{Int}
        @test length(A) == np

        A .= 7
        @test all(==(7), A)
    end

    @testset "writes from every node are visible on rank 0" begin
        A = Torc.pdsm_alloc(np, Int)
        A .= -1

        Torc.wait([Torc.submit(write_rank, A; node = k) for k in 0:np-1])

        @test A == collect(0:np-1)
    end

    @testset "remote reads of data written on rank 0" begin
        A = Torc.pdsm_alloc(4np, Int)
        B = Torc.pdsm_alloc(np, Int)

        A .= 1:4np

        Torc.wait([Torc.submit(partial_sum, A, B; node = k) for k in 0:np-1])

        @test B == [sum(4k+1:4k+4) for k in 0:np-1]
        @test sum(B) == sum(1:4np)
    end

    @testset "element types other than Int" begin
        X = Torc.pdsm_alloc(np, Float64)

        @test X isa Vector{Float64}

        X .= 2.0

        Torc.wait([Torc.submit(scale!, X, 1.5; node = k) for k in 0:np-1])

        @test all(≈(3.0), X)
    end

    @testset "ArgoDSM arrays in views, dictionaries, structs and closures" begin
        A = Torc.pdsm_alloc(np, Int)

        for submit_to in (k -> Torc.submit(write_rank_into, view(A, 1:np); node = k, forced_node = true),
                          k -> Torc.submit(write_rank_dict, Dict(:a => A); node = k, forced_node = true),
                          k -> Torc.submit(write_rank_box, DsmBox(A); node = k, forced_node = true),
                          k -> Torc.submit(() -> write_rank_into(A); node = k, forced_node = true))
            A .= -1

            Torc.wait([submit_to(k) for k in 0:np-1])

            @test A == collect(0:np-1)
        end

        @test length(Torc.runtime._serialize_shm((Torc.pdsm_alloc(10_000, Int),))) < 100
    end
end