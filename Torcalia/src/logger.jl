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

module logger

export init_logger, set_logger_level

using Logging, Dates

const ORANGE    = "\x1b[38;5;214m"
const BOLD_GRAY = "\x1b[1;90m"
const CYAN      = "\x1b[36m"
const GREEN     = "\x1b[32m"
const YELLOW    = "\x1b[33m"
const BLUE      = "\x1b[38;5;33m"
const RED       = "\x1b[31m"
const RESET     = "\x1b[0m"

color_message(level, msg) = level == Logging.Debug ? GREEN*msg*RESET  :
                            level == Logging.Info  ? BLUE*msg*RESET   :
                            level == Logging.Warn  ? YELLOW*msg*RESET :
                            level == Logging.Error ? RED*msg*RESET    : msg

level_string(level) = level == Logging.Debug ? "DEBUG" :
                      level == Logging.Info  ? "INFO"  :
                      level == Logging.Warn  ? "WARNING" :
                      level == Logging.Error ? "ERROR" : string(level)

"""
Logger of the Torcalia runtime: formats the messages logged by Torcalia's own modules and passes every other message,
unchanged, to the logger that was active when Torcalia was loaded (`fallback`), so that loading Torcalia does not
change how the messages of the application and of other packages are logged.
"""
mutable struct TorcLogger <: AbstractLogger
    name::String
    min_level::LogLevel
    fallback::AbstractLogger
end

const TORC_LOGGER = Ref{TorcLogger}()

_is_torcalia(_module) = _module isa Module && Base.moduleroot(_module) === Base.moduleroot(@__MODULE__)

Logging.min_enabled_level(l::TorcLogger) = min(l.min_level, Logging.min_enabled_level(l.fallback))

function Logging.shouldlog(l::TorcLogger, level, _module, group, id)
    _is_torcalia(_module) && return level >= l.min_level

    level >= Logging.min_enabled_level(l.fallback) && Logging.shouldlog(l.fallback, level, _module, group, id)
end

Logging.catch_exceptions(l::TorcLogger) = Logging.catch_exceptions(l.fallback)

function Logging.handle_message(l::TorcLogger, level, msg, _module, group, id, file, line; kwargs...)
    if !_is_torcalia(_module)
        return Logging.handle_message(l.fallback, level, msg, _module, group, id, file, line; kwargs...)
    end

    t = Dates.format(now(), "yyyy-mm-dd HH:MM:SS.sss")
    
    h = string(ORANGE*"["*ORANGE*l.name*" "*BOLD_GRAY*level_string(level)*BOLD_GRAY*"]"*RESET)
    
    println(CYAN*t*RESET, " ", h, " ", color_message(level, msg))
end

function init_logger(min_level::LogLevel)
    name = join(split(string(@__MODULE__), ".")[2:3], ".") |> lowercase
    
    current = global_logger()
    fallback = current isa TorcLogger ? current.fallback : current

    TORC_LOGGER[] = TorcLogger(name, min_level, fallback)

    global_logger(TORC_LOGGER[])
end

"""
    set_logger_level(level::LogLevel)

Sets the minimum severity level for the `Torcalia` logger. Supported levels are `Debug`, `Info`, `Warn`, and `Error`
(default: `Debug`). The level applies only to the messages of `Torcalia`. Messages of the application and of other
packages are not affected.
"""
set_logger_level(level::LogLevel) = (current_logger().min_level = level)

end