# LocalDataWriters.jl

[![Build Status](https://github.com/dylanfesta/LocalDataWriters.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/dylanfesta/LocalDataWriters.jl/actions/workflows/CI.yml?query=branch%3Amain)
[![License: CC0-1.0](https://img.shields.io/badge/License-CC0_1.0-lightgrey.svg)](http://creativecommons.org/publicdomain/zero/1.0/)

Author: Dylan Festa

LocalDataWriters.jl provides utilities for saving data locally during
simulations or scripts. I made this package to complement DrWatson 
with features similar to the `sacred` package in python.
(but only for local saves)

## Constructor

```julia
using LocalDataWriters

writer = LocalDataWriter(
    joinpath(@__DIR__, "tempdata", "my_simulation");
    script_path = @__FILE__,
)

write_parameters(
    writer,
    Dict(
        "n_neurons" => 200,
        "input_noise" => 0.1,
    ),
)
```

`LocalDataWriter(parent_data_dir; script_path = nothing, git_dir = nothing,
timestamp = now(), data_id_width = 3)` creates a local save directory and returns a
`LocalDataWriter` with two absolute paths:

- `writer.parent_data_dir`: the parent directory for all runs.
- `writer.data_dir`: the newly created numbered run directory.

`parent_data_dir` is required and must be an absolute path. Relative paths are
rejected because their meaning depends on Julia's current working directory,
not on the location of the script file. `joinpath(@__DIR__, ...)` is a
convenient way for a script to construct a path relative to its own location.
If the parent directory does not exist, the constructor warns and creates it.
Inside that parent directory, each call creates the next available numbered
folder: `001`, `002`, `003`, and so on. Set `data_id_width` to change the
minimum width (for example, `data_id_width = 5` starts with `00001`); values
lower than one are rejected.

When `script_path` is provided, the constructor copies that script into the run
directory using the name `YYYYMMDD_HHMMSS_<script_name>.jl`. When `script_path`
is omitted, it uses `PROGRAM_FILE` if Julia was launched from a script. If no
script path is available, the run directory is still created.

Each run directory also contains `metadata.toml`, with:

- run metadata: timestamp, run id, parent data directory, and run data
  directory;
- script metadata: original script path and copied script snapshot path;
- Git metadata when available: repository root, commit, branch, and dirty
  status.

By default, the Git repository is detected starting from the directory that
contains the resolved script (`script_path`, or `PROGRAM_FILE` when available).
If no script is known, detection starts from `pwd()`. Pass `git_dir` to choose
the lookup location explicitly; it may name the repository root or any
directory inside the repository:

```julia
writer = LocalDataWriter(
    joinpath(@__DIR__, "tempdata", "my_simulation");
    script_path = @__FILE__,
    git_dir = @__DIR__,
)
```

Simulation parameters are intentionally kept out of `metadata.toml`. Write them
explicitly to `parameters.toml`:

```julia
write_parameters(writer, Dict("input_noise" => 0.1, "n_neurons" => 200))
```

`write_parameters(writer, parameters; overwrite = false)` writes
`parameters.toml` inside `writer.data_dir`. It errors if the file already
exists, unless `overwrite = true` is set.

```julia
write_parameters(writer, Dict("input_noise" => 0.2); overwrite = true)
```

`update_parameters(writer, parameters)` updates an existing `parameters.toml`
and errors if the file is absent. Existing values are preserved unless replaced
by the new dictionary; nested tables are merged recursively.

```julia
update_parameters(writer, Dict("n_neurons" => 250))
```

## Command-Line Parameters

Use `update_from_args` to derive script parameters from a default dictionary
and Julia's `ARGS`:

```julia
default_params = Dict(
    :n_exc => 10,
    :dt => 1.0e-3,
    :use_noise => true,
)

actual_params = update_from_args(default_params, ARGS)
actual_params === nothing && exit()
```

The parser accepts both `--parameter value` and `--parameter=value`. Parameter
names must already exist in the default dictionary, so typos such as
`--n_excc 20` throw an `ArgumentError` instead of silently adding a new
parameter. Returned dictionaries preserve the original key type: `:n_exc`
stays a `Symbol`, while `"n_exc"` stays a `String`.

Values are parsed from the corresponding default value type. Supported defaults
are integers, floating-point numbers, booleans, strings, symbols, and vectors
of those values:

```julia
actual_params = update_from_args(
    default_params,
    ["--n_exc", "20", "--dt=0.002", "--use_noise", "false"],
)
```

Vector values use comma-separated syntax, for example
`--rates=0.1,0.2,0.3`. `--help` and `-h` print usage inferred from the default
dictionary and return `nothing`, allowing the script to exit before running a
simulation.

## Artifacts

Use `add_artifact` to save simulation outputs, intermediate objects as JLD2
files or other dictionaries and arrays of any form.
 Each artifact is written inside `writer.data_dir` using the run timestamp prefix,
and `artifacts.toml` is created or updated with the artifact name, absolute path,
machine-readable file size in bytes, and human-readable file size.

```julia
rates = rand(100)
add_artifact(writer, rates; name = "rates")

weights = rand(100, 100)
add_artifact(writer, "weights", weights)
```

`add_artifact(writer, artifact; name, overwrite = false)` and
`add_artifact(writer, name, artifact; overwrite = false)` error if the artifact
name or target JLD2 file already exists, unless `overwrite = true` is set. The
artifact index uses one metadata table per artifact:

```toml
[artifacts.rates]
path = "/absolute/path/to/20260630_123456_rates.jld2"
size_bytes = 12345
size_human = "12.1 KiB"
```

An ordinary Julia function cannot infer the caller's variable name. For that
case, use the provided macro:

```julia
activity = rand(100)
@add_artifact writer activity
```

This writes `YYYYMMDD_HHMMSS_activity.jld2`, stores the dataset under the name
`"activity"`, and records it in `artifacts.toml`.

## Reader

`LocalDataReader(parent_data_dir, index; data_id_width = 3)` opens an existing numbered run
directory. The index may be an integer or digit string; `1`, `"1"`, and
`"001"` all point to run `001`.

```julia
reader = LocalDataReader(joinpath(@__DIR__, "tempdata", "my_simulation"), 1)

parameters = read_parameters(reader)
rates = read_artifact(reader, "rates")
```

The reader errors if the requested run directory is missing. `read_parameters`
errors if `parameters.toml` is absent, and `read_artifact` errors if
`artifacts.toml`, the named artifact entry, or the JLD2 file is absent.

Generated data should be placed under a directory whose name starts with
`tempdata`, matching the repository convention for local, ignored data.
