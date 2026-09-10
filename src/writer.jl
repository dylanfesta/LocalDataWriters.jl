struct LocalDataWriter
    parent_data_dir::String
    data_dir::String
    timestamp::DateTime
    data_id_width::Int
end

"""
    LocalDataWriter(parent_data_dir; script_path = nothing, git_dir = nothing,
                    timestamp = now(), data_id_width = 3, verbose = true)

Create a local run directory for simulation or analysis outputs.

`parent_data_dir` is required and must be an absolute path. The constructor
makes it if it does not already exist, then
creates the next numbered child directory using `data_id_width` digits (`001`,
`002`, and so on with the default width of three). `data_id_width` must be at
least one. The returned writer stores absolute paths in `parent_data_dir` and
`data_dir`.

If `script_path` is provided, that script is copied into the run directory as
`YYYYMMDD_HHMMSS_<script_name>.jl`. If `script_path` is omitted, the constructor
uses `PROGRAM_FILE` when Julia was launched from a script. Missing or unknown
script paths are recorded as empty metadata fields and do not prevent run
directory creation.

The constructor also writes `metadata.toml` in the run directory. Git metadata
is looked up from `git_dir` when provided. Otherwise, it is looked up from the
directory containing the resolved script, or from `pwd()` when no script is
known. Git searches that start inside a repository use that repository's root.
Metadata
includes the timestamp, run id, absolute data paths, original script path,
script snapshot path, Git root/commit/branch/dirty status when available, and
does not include simulation parameters. Use [`write_parameters`](@ref) and
[`update_parameters`](@ref) to manage `parameters.toml` explicitly.

When `verbose` is `true` (the default), the constructor logs the resolved
script path, run ID, data directory, and whether a Git repository was found.
Pass `verbose = false` to suppress this summary.
"""
function LocalDataWriter(
    parent_data_dir::AbstractString;
    script_path::Union{Nothing,AbstractString} = nothing,
    git_dir::Union{Nothing,AbstractString} = nothing,
    timestamp::DateTime = now(),
    data_id_width::Integer = 3,
    verbose::Bool = true,
)
    data_id_width >= 1 || throw(ArgumentError("data_id_width must be at least 1"))
    isabspath(parent_data_dir) || throw(
        ArgumentError("parent_data_dir must be an absolute path: $(repr(parent_data_dir))"),
    )
    parent_dir = normpath(parent_data_dir)

    if !isdir(parent_dir)
        @warn "Creating missing local data directory" parent_dir
        mkpath(parent_dir)
    end

    run_id, run_dir = create_next_run_dir(parent_dir, data_id_width)
    script_file = resolve_script_path(script_path)
    git_search_dir = resolve_git_dir(git_dir, script_file)
    script_snapshot = snapshot_script(script_file, run_dir, timestamp)
    metadata = write_metadata(
        run_dir;
        timestamp,
        run_id,
        parent_dir,
        script_file,
        script_snapshot,
        git_search_dir,
    )
    verbose &&
        log_writer_details(run_id, run_dir, script_file, git_search_dir, metadata["git"])

    return LocalDataWriter(parent_dir, run_dir, timestamp, data_id_width)
end

function log_writer_details(
    run_id::AbstractString,
    run_dir::AbstractString,
    script_file::Union{Nothing,AbstractString},
    git_search_dir::AbstractString,
    git::AbstractDict,
)
    script_path = something(script_file, "not available")
    data_dir = run_dir
    @info "LocalDataWriter created run" run_id script_path data_dir
    if haskey(git, "root")
        git_root = git["root"]
        @info "Git repository found" git_root
    else
        search_directory = git_search_dir
        @warn "Git repository not found" search_directory
    end
    return nothing
end

function resolve_git_dir(
    git_dir::Union{Nothing,AbstractString},
    script_file::Union{Nothing,AbstractString},
)
    git_dir !== nothing && return abspath(git_dir)
    script_file !== nothing && return dirname(script_file)
    return pwd()
end

"""
    write_parameters(writer::LocalDataWriter, parameters; overwrite = false)

Write `parameters` to `parameters.toml` inside `writer.data_dir`.

This method errors if `parameters.toml` already exists. Pass
`overwrite = true` to replace an existing file intentionally. Values are
converted to TOML-compatible representations before writing.
"""
function write_parameters(
    writer::LocalDataWriter,
    parameters::AbstractDict;
    overwrite::Bool = false,
)
    path = parameters_file(writer)

    if isfile(path) && !overwrite
        error("parameters.toml already exists at $(path); pass overwrite = true to replace it")
    end

    write_toml_file(path, toml_value(parameters))
    return path
end

"""
    update_parameters(writer::LocalDataWriter, parameters)

Update `parameters.toml` inside `writer.data_dir`.

This method errors if `parameters.toml` does not already exist. Existing
top-level values are preserved unless replaced by `parameters`; nested tables
are merged recursively.
"""
function update_parameters(writer::LocalDataWriter, parameters::AbstractDict)
    path = parameters_file(writer)

    if !isfile(path)
        error("parameters.toml does not exist at $(path); call write_parameters first")
    end

    existing = TOML.parsefile(path)
    recursive_merge!(existing, toml_value(parameters))
    write_toml_file(path, existing)
    return path
end

"""
    add_artifact(writer::LocalDataWriter, artifact; name, overwrite = false)
    add_artifact(writer::LocalDataWriter, name, artifact; overwrite = false)

Write `artifact` to a JLD2 file inside `writer.data_dir` and record artifact
metadata in `artifacts.toml`.

The stored JLD2 dataset uses the same name as the artifact entry. Existing
artifact entries or target files cause an error unless `overwrite = true`.
Each artifact entry includes the absolute file path, a machine-readable
`size_bytes` integer, and a human-readable `size_human` string.
"""
function add_artifact(
    writer::LocalDataWriter,
    artifact;
    name::Union{Nothing,AbstractString,Symbol} = nothing,
    overwrite::Bool = false,
)
    name === nothing && error(
        "artifact name is required; pass name = \"...\" or use @add_artifact writer variable",
    )

    artifact_name = artifact_name_string(name)
    path = artifact_file(writer, artifact_name)

    if isfile(path) && !overwrite
        error("artifact file already exists at $(path); pass overwrite = true to replace it")
    end

    index = artifact_index(writer)
    artifacts = get_artifacts_table!(index)
    if haskey(artifacts, artifact_name) && !overwrite
        error("artifact $(artifact_name) already exists; pass overwrite = true to replace it")
    end

    JLD2.jldopen(path, "w") do file
        file[artifact_name] = artifact
    end

    artifacts[artifact_name] = artifact_metadata(path)
    write_toml_file(artifacts_file(writer), index)
    return path
end

"""
    add_file_artifact(writer::LocalDataWriter, file_path;
                      name = nothing, delete_source = false, overwrite = false)

Copy an existing file into `writer.data_dir` and record its metadata in
`artifacts.toml`.

The copied file keeps its original extension and receives the usual run
timestamp prefix. By default, its artifact name is the source filename without
the extension; pass `name` to choose another name. This provides flexibility
to save data with a preferred format and style, such as HDF5, before adding the
result to the run.

`file_path` must be an absolute path to a file. Existing artifact entries or
target files cause an error unless `overwrite = true`. If
`delete_source = true`, the source is deleted only after the copied file has
the same SHA-256 checksum and the artifact index has been updated successfully.
"""
function add_file_artifact(
    writer::LocalDataWriter,
    file_path::AbstractString;
    name::Union{Nothing,AbstractString,Symbol} = nothing,
    delete_source::Bool = false,
    overwrite::Bool = false,
)
    isabspath(file_path) ||
        throw(ArgumentError("file_path must be an absolute path: $(repr(file_path))"))
    source_path = normpath(file_path)
    isfile(source_path) || error("artifact source file does not exist at $(source_path)")

    source_filename = basename(source_path)
    default_name, extension = splitext(source_filename)
    artifact_name = artifact_name_string(something(name, default_name))
    path = file_artifact_path(writer, artifact_name, extension)

    source_path == path && error("artifact source and destination are the same file: $(path)")
    if isfile(path) && !overwrite
        error("artifact file already exists at $(path); pass overwrite = true to replace it")
    end

    index = artifact_index(writer)
    artifacts = get_artifacts_table!(index)
    if haskey(artifacts, artifact_name) && !overwrite
        error("artifact $(artifact_name) already exists; pass overwrite = true to replace it")
    end

    cp(source_path, path; force = overwrite)
    if delete_source && !files_have_same_checksum(source_path, path)
        error(
            "copied artifact checksum does not match its source; " *
            "source file was not deleted: $(source_path)",
        )
    end
    artifacts[artifact_name] = artifact_metadata(path)
    write_toml_file(artifacts_file(writer), index)
    delete_source && rm(source_path)
    return path
end

function files_have_same_checksum(first_path::AbstractString, second_path::AbstractString)
    return file_checksum(first_path) == file_checksum(second_path)
end

file_checksum(path::AbstractString) = open(SHA.sha256, path)

function add_artifact(
    writer::LocalDataWriter,
    name::Union{AbstractString,Symbol},
    artifact;
    overwrite::Bool = false,
)
    return add_artifact(writer, artifact; name, overwrite)
end

"""
    @add_artifact writer variables...

Write each variable as a separate artifact, using its variable name as the
artifact name. A single variable returns its artifact path; multiple variables
return a tuple of artifact paths in the same order.

For expressions or computed values, call `add_artifact(writer, value; name =
"explicit_name")` instead.
"""
macro add_artifact(writer, artifacts...)
    isempty(artifacts) && error("@add_artifact requires at least one variable")
    all(artifact -> artifact isa Symbol, artifacts) ||
        error("@add_artifact can only infer names for variables")

    calls = map(artifacts) do artifact
        :(add_artifact($(esc(writer)), $(esc(artifact)); name = $(string(artifact))))
    end

    return length(calls) == 1 ? only(calls) : Expr(:tuple, calls...)
end

function create_next_run_dir(parent_dir::AbstractString, data_id_width::Integer)
    i = 1
    while true
        run_id = lpad(i, data_id_width, '0')
        run_dir = joinpath(parent_dir, run_id)
        try
            mkdir(run_dir)
            return run_id, run_dir
        catch
            if isdir(run_dir)
                i += 1
                continue
            end
            rethrow()
        end
    end
end

function resolve_script_path(script_path::Union{Nothing,AbstractString})
    if script_path !== nothing
        return abspath(script_path)
    end

    if !isempty(PROGRAM_FILE)
        return abspath(PROGRAM_FILE)
    end

    return nothing
end

function snapshot_script(
    script_path::Union{Nothing,String},
    run_dir::AbstractString,
    timestamp::DateTime,
)
    if script_path === nothing
        return nothing
    end

    if !isfile(script_path)
        @warn "Script path does not exist; skipping script snapshot" script_path
        return nothing
    end

    snapshot_path = joinpath(run_dir, "$(timestamp_label(timestamp))_$(basename(script_path))")
    cp(script_path, snapshot_path)
    return snapshot_path
end

function write_metadata(
    run_dir::AbstractString;
    timestamp::DateTime,
    run_id::AbstractString,
    parent_dir::AbstractString,
    script_file::Union{Nothing,String},
    script_snapshot::Union{Nothing,String},
    git_search_dir::AbstractString,
)
    metadata_path = joinpath(run_dir, "metadata.toml")
    metadata = Dict{String,Any}(
        "run" => Dict{String,Any}(
            "timestamp" => Dates.format(timestamp, dateformat"yyyy-mm-ddTHH:MM:SS"),
            "run_id" => run_id,
            "parent_data_dir" => parent_dir,
            "data_dir" => run_dir,
        ),
        "script" => Dict{String,Any}(
            "path" => something(script_file, ""),
            "snapshot_path" => something(script_snapshot, ""),
        ),
        "git" => git_metadata(git_search_dir),
    )

    write_toml_file(metadata_path, metadata)
    return metadata
end

parameters_file(run::Union{LocalDataWriter,LocalDataReader}) =
    joinpath(run.data_dir, "parameters.toml")

artifacts_file(run::Union{LocalDataWriter,LocalDataReader}) =
    joinpath(run.data_dir, "artifacts.toml")

function artifact_file(writer::LocalDataWriter, name::AbstractString)
    filename = "$(timestamp_label(writer.timestamp))_$(artifact_filename(name)).jld2"
    return joinpath(writer.data_dir, filename)
end

function file_artifact_path(
    writer::LocalDataWriter,
    name::AbstractString,
    extension::AbstractString,
)
    filename = "$(timestamp_label(writer.timestamp))_$(artifact_filename(name))$(extension)"
    return joinpath(writer.data_dir, filename)
end

timestamp_label(timestamp::DateTime) = Dates.format(timestamp, dateformat"yyyymmdd_HHMMSS")

artifact_name_string(name::Union{AbstractString,Symbol}) = artifact_name_string(string(name))

function artifact_name_string(name::AbstractString)
    stripped = strip(name)
    isempty(stripped) && error("artifact name must not be empty")
    return stripped
end

function artifact_filename(name::AbstractString)
    filename = replace(name, r"[^A-Za-z0-9_.-]" => "_")
    isempty(filename) && error("artifact name cannot be converted to a file name")
    return filename
end

function artifact_index(writer::LocalDataWriter)
    path = artifacts_file(writer)
    isfile(path) || return Dict{String,Any}("artifacts" => Dict{String,Any}())
    return TOML.parsefile(path)
end

function artifact_metadata(path::AbstractString)
    size_bytes = filesize(path)
    return Dict{String,Any}(
        "path" => path,
        "size_bytes" => size_bytes,
        "size_human" => human_file_size(size_bytes),
    )
end

function human_file_size(size_bytes::Integer)
    size_bytes < 0 && error("file size must be non-negative")

    units = ("B", "KiB", "MiB", "GiB", "TiB")
    size = Float64(size_bytes)
    unit_index = firstindex(units)

    while size >= 1024.0 && unit_index < lastindex(units)
        size /= 1024.0
        unit_index += 1
    end

    if unit_index == firstindex(units)
        return "$(size_bytes) B"
    end

    return "$(round(size; digits = 1)) $(units[unit_index])"
end

function get_artifacts_table(index::AbstractDict)
    artifacts = get(index, "artifacts", nothing)
    artifacts isa AbstractDict || error("artifacts.toml does not contain an artifacts table")
    return artifacts
end

function get_artifacts_table!(index::AbstractDict)
    artifacts = get!(index, "artifacts", Dict{String,Any}())
    artifacts isa AbstractDict || error("artifacts.toml does not contain an artifacts table")
    return artifacts
end

function write_toml_file(path::AbstractString, data::AbstractDict)
    open(path, "w") do io
        TOML.print(io, data; sorted = true)
    end
    return nothing
end

function recursive_merge!(target::AbstractDict, source::AbstractDict)
    for (key, value) in source
        if haskey(target, key) && target[key] isa AbstractDict && value isa AbstractDict
            recursive_merge!(target[key], value)
        else
            target[key] = value
        end
    end

    return target
end

function git_metadata(dir::AbstractString)
    root = git_read(["rev-parse", "--show-toplevel"], dir)
    root === nothing && return Dict{String,Any}()

    metadata = Dict{String,Any}("root" => root)

    commit = git_read(["rev-parse", "HEAD"], root)
    commit !== nothing && (metadata["commit"] = commit)

    branch = git_read(["branch", "--show-current"], root)
    branch !== nothing && !isempty(branch) && (metadata["branch"] = branch)

    metadata["dirty"] = !git_success(["diff", "--quiet"], root) ||
                        !git_success(["diff", "--cached", "--quiet"], root)

    return metadata
end

function git_read(args::Vector{String}, dir::AbstractString)
    try
        return strip(read(Cmd(String["git", "-C", dir, args...]), String))
    catch
        return nothing
    end
end

function git_success(args::Vector{String}, dir::AbstractString)
    cmd = Cmd(String["git", "-C", dir, args...])
    return success(Cmd(cmd; ignorestatus = true))
end

toml_value(x::AbstractString) = String(x)
toml_value(x::Union{Bool,Integer,AbstractFloat}) = x
toml_value(x::Dates.TimeType) = string(x)
toml_value(x::Nothing) = ""

function toml_value(x::AbstractDict)
    return Dict{String,Any}(string(k) => toml_value(v) for (k, v) in x)
end

function toml_value(x::AbstractVector)
    values = Any[toml_value(v) for v in x]
    isempty(values) && return String[]

    first_type = typeof(first(values))
    all(v -> typeof(v) == first_type, values) && return values

    return string.(values)
end

toml_value(x) = string(x)
