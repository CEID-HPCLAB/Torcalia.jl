# Configuration

## Environment Variables

- `TORCALIA_DISTRIBUTION_POLICY` (`String`): Specifies the task scheduling policy used by the `Torcalia` runtime. Accepted values are `ROUND_ROBIN` (default), `WRR`, `LOCAL`, and `RANDOM`. Values are case-insensitive. If an invalid value is provided, the runtime falls back to `ROUND_ROBIN`.

- `TORCALIA_STEALING` (`Bool`): Controls whether inter-node work stealing is enabled. Accepted values are case-insensitive. Work stealing is disabled by default. If an invalid value is provided, work stealing remains disabled.

!!! note
    Setting `TORCALIA_STEALING` to `true` enables the work-stealing mechanism.

- `TORCALIA_BLOCKTIME` (`Float64`): Specifies the number of seconds an idle worker thread spins while looking for work before it sleeps until new work arrives or the tasks it waits for complete (default: `0.0001`). Larger values reduce wake-up latency at the cost of CPU time; a value of `0` makes idle workers sleep immediately, which is useful when the number of threads exceeds the number of cores.

- `TORCALIA_STEAL_MAX` (`Int`): Specifies the maximum number of tasks that a single work-stealing request takes from the victim process (default: `8`). The victim hands out half of the stealable tasks it finds, coarsest first, and at least one; the thief executes the first one and queues the rest locally.

- `TORCALIA_WORKER_YIELDTIME` (`Float64`): Specifies the maximum number of seconds a worker thread waits between successive checks while polling for MPI messages, e.g., for a work-stealing response (default: `0.01`).

- `TORCALIA_MANAGER_YIELDTIME` (`Float64`): Specifies the maximum number of seconds the manager thread waits between successive checks for incoming MPI messages (default: `0.01`). The waiting time starts at one microsecond and doubles while no message arrives, up to this value.

## Logging

```julia
set_logger_level(level::LogLevel)
```

Sets the minimum severity level for the `Torcalia` logger. Supported levels are `Debug`, `Info`, `Warn`, and `Error` (default: `Debug`). The level applies only to the messages of `Torcalia`. Messages of the application and of other packages are not affected.
