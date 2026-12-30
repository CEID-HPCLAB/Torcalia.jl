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

module ArgoDSMBindings

export argo_init, argo_finalize, argo_barrier, collective_alloc, ArgoDSM_INITIALIZED

using Base: Ptr, Csize_t, Cint, Cvoid
using Libdl

const libargo_path   = joinpath(@__DIR__, "lib", "libargo.so")
const libbackend_path = joinpath(@__DIR__, "lib", "libargobackend-mpi.so")

const _libargo_loaded = Ref(false)

const _argo_barrier_fptr = Ref{Ptr{Cvoid}}(C_NULL)
const _collective_alloc_fptr = Ref{Ptr{Cvoid}}(C_NULL)
const _argo_finalize_fptr = Ref{Ptr{Cvoid}}(C_NULL)

# Flag to indicate whether ArgoDSM has been initialized
const ArgoDSM_INITIALIZED = Ref(false)

function ld_libargo()
    if !_libargo_loaded[]
        Libdl.dlopen(libbackend_path, Libdl.RTLD_GLOBAL)
        lib = Libdl.dlopen(libargo_path, Libdl.RTLD_GLOBAL)

        _argo_barrier_fptr[] = Libdl.dlsym(lib, :argo_barrier)
        _collective_alloc_fptr[] = Libdl.dlsym(lib, :collective_alloc)
        _argo_finalize_fptr[] = Libdl.dlsym(lib, :argo_finalize)
        _libargo_loaded[] = true
    end
end

"""
    @_blocking_ccall fptr(args...)::RetType

Calls the C function at the address `fptr`, which blocks until all MPI processes call it, as a call that is safe for
garbage collection, from Julia 1.12 on.

Otherwise, a garbage collection that another thread of the same MPI process starts meanwhile waits for the call to
return, and the call may never return: e.g., the thread that would send the task that calls `argo_barrier` on another
MPI process waits for the collection, while the collection waits for the barrier. The C function must not access Julia
objects.
"""
macro _blocking_ccall(call)
    @static if VERSION >= v"1.12"
        esc(:(@ccall gc_safe = true $call))
    else
        esc(:(@ccall $call))
    end
end

"""
    argo_init(mem::Int, cache::Int)

Initializes the ArgoDSM runtime environment with the specified memory and cache sizes.

- `mem`: The total memory size (in bytes) to be allocated for the ArgoDSM runtime system.
- `cache`: The cache size (in bytes) to be used by the ArgoDSM runtime system.
"""
function argo_init(mem::Int, cache::Int)
    ld_libargo()
    if !ArgoDSM_INITIALIZED[]
        ccall((:argo_init, libargo_path), Cvoid, (Csize_t, Csize_t), mem, cache)
         ArgoDSM_INITIALIZED[] = true
    end
end

"""
    argo_finalize()

Finalizes the ArgoDSM runtime environment, releasing any resources allocated during initialization.
"""
function argo_finalize()
    if ArgoDSM_INITIALIZED[]
        fptr = _argo_finalize_fptr[]

        @_blocking_ccall $fptr()::Cvoid
        ArgoDSM_INITIALIZED[]  = false
    end
end
atexit(argo_finalize)

"""
    argo_node_id()::Int

Returns the ID of the calling MPI process within the ArgoDSM runtime environment.
"""
function argo_node_id()::Int
    ld_libargo()
    ccall((:argo_node_id, libargo_path), Cint, ())
end

"""
    argo_number_of_nodes()::Int

Returns the total number of nodes in the ArgoDSM runtime environment.
"""
function argo_number_of_nodes()::Int
    ld_libargo()
    ccall((:argo_number_of_nodes, libargo_path), Cint, ())
end

"""
    argo_barrier(tag::Int)

Synchronizes all MPI processes in the ArgoDSM runtime environment. 

- `tag`: An integer tag used to identify the barrier operation.
"""
function argo_barrier(tag::Int)
    ld_libargo()
    fptr = _argo_barrier_fptr[]
    ctag = Cint(tag)

    @_blocking_ccall $fptr(ctag::Cint)::Cvoid
end

"""
    collective_alloc(bytes::Int)::Ptr{Cvoid}

Allocates a block of memory of the specified size (in bytes) across all MPI processes in the ArgoDSM runtime environment.

Returns a pointer to the allocated memory block.

- `bytes`: The size of the memory block to allocate (in bytes).
"""
function collective_alloc(bytes::Int)::Ptr{Cvoid}
    ld_libargo()
    fptr = _collective_alloc_fptr[]
    nbytes = Csize_t(bytes)

    ptr = @_blocking_ccall $fptr(nbytes::Csize_t)::Ptr{Cvoid}
    if ptr == C_NULL
        error("ArgoDSM collective allocation failed for $bytes bytes")
    end
    
    ptr
end

end