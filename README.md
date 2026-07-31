# LocalDataWriters.jl

[![Build Status](https://github.com/dylanfesta/LocalDataWriters.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/dylanfesta/LocalDataWriters.jl/actions/workflows/CI.yml?query=branch%3Amain)
[![License: CC0-1.0](https://img.shields.io/badge/License-CC0_1.0-lightgrey.svg)](http://creativecommons.org/publicdomain/zero/1.0/)

Author: Dylan Festa

LocalDataWriters.jl provides utilities for saving data locally during
simulations or scripts. I made this package to complement DrWatson 
with features similar to the `sacred` package in python, but for now
I am only considering local saves.

## Workflow

### Constructor

First define the writer, the only required argument is the parent
folder where all simulation data will be saved.

```julia
using LocalDataWriters
# the parent directory for all saves of this script is 
# "tempdata" in the same directory as the script being run
# it's also convenient to point at the script path
my_writer = LocalDataWriter(joinpath(@__DIR__, "tempdata"); 
                            script_path = @__FILE__)
```

Second step: define ALL default simulation parameters in
a dictionary.

```julia
default_params = Dict(
  :n_units => 100
  :noise_lavel => 0.1
  :t_tot => 200.0
)
```

Then **update** the parameters based on the input argument
of the script (if any is provided)

```julia
actual_params = update_from_args(default_params, ARGS)
```

This is very useful when parallelizing and testing multiple
parameters with multiple script calls.

Finally store the parameters on disk as a TOML file.
```julia
write_parameters(my_writer,actual_params)
```

## Constructor

```julia
using LocalDataWriters

writer = LocalDataWriter(
    joinpath(@__DIR__, "tempdata", "my_simulation");
    script_path = @__FILE__,
)

write_parameters(
    my_writer,
    Dict(
        :n_neurons => 200,
        :input_noise => 0.1,
    ),
)
```

`LocalDataWriter(parent_data_dir; script_path = nothing, git_dir = nothing,
timestamp = now(), data_id_width = 3, verbose = true)` creates a local save
directory and returns a `LocalDataWriter` with two absolute paths:

- `writer.parent_data_dir`: the parent directory for all runs.
- `writer.data_dir`: the newly created numbered run directory.

`parent_data_dir` is required and must be an absolute path. Use for example
`joinpath(@__DIR__, "local_saves")`.

If the parent directory does not exist, the constructor warns and creates it.
Inside that parent directory, each call creates the next available numbered
folder: `001`, `002`, `003`, and so on. Set `data_id_width` to change the
minimum width (for example, `data_id_width = 5` starts with `00001`).

By default, the constructor logs the resolved script path, run ID, data
directory, and whether it found a Git repository. Set `verbose = false` to
suppress this summary.

When `script_path` is provided, the constructor copies that script into the run
directory using the name `YYYYMMDD_HHMMSS_<script_name>.jl`. When `script_path`
is omitted, it uses `PROGRAM_FILE` if Julia was launched from a script.

Each run directory also contains `metadata.toml`, with:

- run metadata: timestamp, run id, parent data directory, and run data
  directory;
- script metadata: original script path and copied script snapshot path;
- Git metadata when available: repository root, commit, branch, and dirty
  status.

By default, the Git repository is detected starting from the directory that
contains the resolved script (`script_path`, or `PROGRAM_FILE` when available).
If no script is known, detection starts from `pwd()`. Pass `git_dir` to choose
the lookup location explicitly.

Simulation parameters are intentionally kept out of `metadata.toml`.
The user needs to write them explicitly to `parameters.toml`:

```julia
write_parameters(writer, Dict("input_noise" => 0.1, "n_units" => 200))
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
update_parameters(writer, Dict("n_units" => 250))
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

Use `add_artifact` to save simulation outputs and intermediate objects as JLD2
files. An artifact can be an array, a dictionary containing several related
results, or any other value supported by JLD2.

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

The `@add_artifact` macro uses each variable's name as its artifact name. Pass
one or more variables; each is saved as a separate artifact in its own file:

```julia
activity = rand(100)
spike_counts = rand(1:10, 100)
activity_path, spike_counts_path = @add_artifact writer activity spike_counts
```

This writes `YYYYMMDD_HHMMSS_activity.jld2` and
`YYYYMMDD_HHMMSS_spike_counts.jld2`, stores each dataset under its variable
name, and records both in `artifacts.toml`. With one variable, the macro returns
one path; with multiple variables, it returns a tuple of paths in the same
order.

To use your own preferred saving format and style, write the file yourself and
then add it with `add_file_artifact`. This is useful for formats such as HDF5:

```julia
hdf5_path = joinpath(@__DIR__, "results.h5")
# Save results to hdf5_path with your preferred HDF5 library.
saved_path = add_file_artifact(writer, hdf5_path)
```

The path must be absolute. The file is copied into `writer.data_dir` with the
usual timestamp prefix, its extension is preserved, and its metadata is added
to `artifacts.toml`. The artifact name defaults to the filename without its
extension, or it can be set explicitly. The source is retained by default; set
`delete_source = true` to remove it after a successful copy. Before deletion,
the source and copy are compared using a platform-independent SHA-256 checksum;
the source is retained if they do not match:

```julia
add_file_artifact(
    writer,
    hdf5_path;
    name = "final_state",
    delete_source = true,
)
```

As with `add_artifact`, pass `overwrite = true` to replace an existing artifact
entry and destination file intentionally.

## Reader

`LocalDataReader(parent_data_dir, index)` opens an existing numbered run
directory. The index may be an integer or digit string. Padding does not need
to be specified: `1`, `"1"`, and `"001"` all select whichever directory has
the integer value `1`. If multiple directories represent the same integer,
such as `01` and `001`, the reader reports an ambiguity instead of choosing one.

```julia
reader = LocalDataReader(joinpath(@__DIR__, "tempdata", "my_simulation"), 1)

parameters = read_parameters(reader)
artifact_names = list_artifacts(reader)
rates_path = get_artifact_path(reader, "rates")
first_artifact = read_artifact(reader, artifact_names[1])
```

The reader errors if the requested run directory is missing. `read_parameters`
errors if `parameters.toml` is absent. `list_artifacts` returns artifact names
in alphabetical order, or an empty vector if the run has no artifact index.
`get_artifact_path` returns the indexed path, which is useful for artifacts in
formats handled by another package. `get_artifact_path` and `read_artifact`
error if `artifacts.toml`, the named artifact entry, or the artifact file is
absent.
