
"""
Checks that runtime failures end the program with an error instead of a hang.

Executed once, as a single Julia process without `mpiexec`; each check launches its own MPI program.
"""

using Test
using MPI

const PROJECT = dirname(Base.active_project())
const THREADS = VERSION >= v"1.12" ? "2,0" : "2"

"""
    run_program(code::String, nprocs::Int; timeout::Real = 300, threads::String = THREADS)::Tuple{Symbol, String}

Runs `code` with `nprocs` MPI processes, each with `threads` threads, and returns `(:failed, output)` or `(:passed, output)`
if the program exited, or `(:timed_out, output)` if it was still running after `timeout` seconds.
"""
function run_program(code::String, nprocs::Int; timeout::Real = 300, threads::String = THREADS)::Tuple{Symbol, String}
    julia = `$(Base.julia_cmd()) --startup-file=no --project=$PROJECT --threads=$threads -e $code` 
    out = Base.BufferStream()
    
    proc = run(pipeline(ignorestatus(`$(MPI.mpiexec()) -n $nprocs $julia`); stdout = out, stderr = out); wait = false)

    if timedwait(() -> process_exited(proc), timeout; pollint = 0.5) === :timed_out
        kill(proc); sleep(2); process_exited(proc) || kill(proc, Base.SIGKILL)
        close(out)
        
        return :timed_out, String(read(out))
    end

    close(out)
    
    (success(proc) ? :passed : :failed), String(read(out))
end

@testset "failure handling" begin
    @testset "a failing manager thread aborts the program" begin
        # Rank 0 sends a malformed "enqueue" message (no `:level`) to the manager thread of rank 1,
        # which throws a `KeyError` while handling it
        code = """
            import Torcalia as Torc
            const RT = Torc.runtime
            
            Torc.init() do
                RT._send(Dict{Symbol, Any}(:type => "enqueue"), RT.ctx[].comm; dest = 1, tag = RT.config.TORCALIA_MANAGER_TAG)
                Torc.wait(Torc.submit(sleep, 600; node = 1, forced_node = true))
            end
        """

        status, output = run_program(code, 2)

        status == :failed || println(output)
        
        @test status == :failed
        @test occursin("manager thread of MPI process 1 failed", output)
        @test occursin("KeyError", output)
    end

    @testset "a failing task aborts the program" begin
        code = """
            import Torcalia as Torc

            fail(x) = error("task failed on purpose: \$x")

            Torc.init() do
                Torc.submit(fail, 7; node = 1, forced_node = true)
                Torc.wait()
            end
        """

        status, output = run_program(code, 2; timeout = 120)

        status == :failed || println(output)

        @test status == :failed
        @test occursin("a task (function `fail`) failed on MPI process 1", output)
        @test occursin("task failed on purpose: 7", output)
    end

    @testset "a failing main function aborts the program" begin
        code = """
            import Torcalia as Torc

            Torc.init() do
                Torc.wait(Torc.submit(sqrt, 4.0))
                error("main failed on purpose")
            end
        """

        status, output = run_program(code, 1; timeout = 120)
        status == :failed || println(output)

        @test status == :failed
        @test occursin("the main function failed on MPI process 0", output)
        @test occursin("main failed on purpose", output)
    end

    @testset "too few threads per MPI process are reported by init" begin
        code = """
            import Torcalia as Torc

            println("Torcalia loaded")

            Torc.init(() -> nothing)
        """

        status, output = run_program(code, 2; timeout = 120, threads = VERSION >= v"1.12" ? "1,0" : "1")

        status == :failed || println(output)

        @test status == :failed
        @test count("Torcalia loaded", output) == 2
        @test occursin("requires at least 2 threads", output)
    end

    @testset "waiting for a Future received before its task completed fails" begin
        for case in ("returned", "captured")
            code = """
                import Torcalia as Torc

                inner() = (sleep(1); 42)
                outer() = Torc.submit(inner)
                slow() = (sleep(1); 41)

                Torc.init() do
                    if "$case" == "returned"
                        f = Torc.result(Torc.submit(outer; node = 1, forced_node = true))

                        Torc.result(f)
                    else
                        f = Torc.submit(slow; node = 0, forced_node = true)

                        Torc.result(Torc.submit(() -> Torc.result(f) + 1; node = 1, forced_node = true))
                    end
                end
            """

            status, output = run_program(code, 2; timeout = 120)

            status == :failed || println(output)

            @test status == :failed
            @test occursin("received from another MPI process before its task completed", output)
        end
    end

    @testset "a remote task may complete before the child tasks that it did not wait for" begin
        # The child runs on the process of its parent (1) or on another one (2), but not on that of the main function, whose
        # only worker is busy
        for child_node in (1, 2)
            code = """
                import Torcalia as Torc

                child() = (sleep(0.5); println("child ran"))
                parent(node) = (Torc.submit(child; node = node, forced_node = true); nothing)

                Torc.init() do
                    Torc.wait(Torc.submit(parent, $child_node; node = 1, forced_node = true))

                    sleep(2)
                    println("main done")
                end
            """

            status, output = run_program(code, 3; timeout = 120)

            status == :passed || println(output)

            @test status == :passed
            @test occursin("child ran", output) && occursin("main done", output)
        end
    end

    @testset "tasks that the main function did not wait for are executed" begin
        # Without the implicit wait at the end of the main function, the tasks queued on rank 0 were lost at shutdown
        code = """
            import Torcalia as Torc

            mark(i) = (sleep(0.2); println("task \$i ran"))

            Torc.init() do
                foreach(i -> Torc.submit(mark, i; node = i % 2, forced_node = true), 1:4)
            end
        """

        status, output = run_program(code, 2; timeout = 120)

        status == :passed || println(output)

        @test status == :passed
        @test all(i -> occursin("task $i ran", output), 1:4)
    end
end