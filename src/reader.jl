struct LocalDataReader
    parent_data_dir::String
    data_dir::String
    index::String
end

"""
    LocalDataReader(parent_data_dir, index)

Create a reader for an existing run directory.

`index` may be an integer (`1`) or a digit string (`"001"` or `"1"`). The
reader finds the numeric directory with the same integer value, independently
of its zero-padding. The constructor errors if the target run directory is
absent or if multiple directory names represent the same integer (for example,
`03` and `003`).
"""
function LocalDataReader(
    parent_data_dir::AbstractString,
    index::Union{Integer,AbstractString},
)
    parent_dir = abspath(parent_data_dir)
    isdir(parent_dir) || error("parent data directory does not exist at $(parent_dir)")

    run_index = run_index_from_input(index)
    run_dirs = discover_run_dirs(parent_dir)

    if !haskey(run_dirs, run_index)
        error("run directory for index $(run_index) does not exist in $(parent_dir)")
    end

    run_dir = run_dirs[run_index]
    run_id = basename(run_dir)
    return LocalDataReader(parent_dir, run_dir, run_id)
end

function discover_run_dirs(parent_dir::AbstractString)
    candidates = Dict{BigInt,Vector{String}}()

    for path in readdir(parent_dir; join = true)
        name = basename(path)
        isdir(path) && is_ascii_digits(name) || continue
        push!(get!(candidates, parse(BigInt, name), String[]), path)
    end

    ambiguous_indices = sort!([index for (index, paths) in candidates if length(paths) > 1])
    if !isempty(ambiguous_indices)
        details = join(
            [
                "$(index): $(join(sort!(basename.(candidates[index]); by = name -> (length(name), name)), ", "))" for
                index in ambiguous_indices
            ],
            "; ",
        )
        error(
            "ambiguous run directories in $(parent_dir); each integer index must have " *
            "exactly one directory ($(details))",
        )
    end

    return Dict(index => only(paths) for (index, paths) in candidates)
end

"""
    read_parameters(reader::LocalDataReader)

Read `parameters.toml` from `reader.data_dir`.

This method errors if the parameters file is absent.
"""
function read_parameters(reader::LocalDataReader)
    path = parameters_file(reader)

    if !isfile(path)
        error("parameters.toml does not exist at $(path)")
    end

    return TOML.parsefile(path)
end

"""
    list_artifacts(reader::LocalDataReader)

Return the names of the artifacts listed for this run, sorted alphabetically.

An empty vector is returned when the run has no `artifacts.toml` file.
"""
function list_artifacts(reader::LocalDataReader)
    index_path = artifacts_file(reader)
    isfile(index_path) || return String[]

    artifacts = get_artifacts_table(TOML.parsefile(index_path))
    return sort!(String.(collect(keys(artifacts))))
end

"""
    get_artifact_path(reader::LocalDataReader, name)

Return the path of the named artifact from `artifacts.toml`.

This method accepts a string or symbol name and errors if `artifacts.toml`, the
named entry, or the artifact file is absent. Both current metadata-table entries
and legacy plain-string path entries are supported.
"""
function get_artifact_path(
    reader::LocalDataReader,
    name::Union{AbstractString,Symbol},
)
    artifact_name = artifact_name_string(name)
    index_path = artifacts_file(reader)

    if !isfile(index_path)
        error("artifacts.toml does not exist at $(index_path)")
    end

    artifacts = get_artifacts_table(TOML.parsefile(index_path))
    if !haskey(artifacts, artifact_name)
        error("artifact $(artifact_name) is not listed in $(index_path)")
    end

    path = artifact_path(artifacts[artifact_name], artifact_name, index_path)
    if !isfile(path)
        error("artifact file does not exist at $(path)")
    end

    return path
end

"""
    read_artifact(reader::LocalDataReader, name)

Read an artifact listed in `artifacts.toml` from its JLD2 file.

This method errors if `artifacts.toml`, the named artifact entry, or the JLD2
file is absent. Artifact entries written by current versions are metadata
tables with a `path` field; older plain-string path entries are still accepted.
"""
function read_artifact(reader::LocalDataReader, name::Union{AbstractString,Symbol})
    artifact_name = artifact_name_string(name)
    path = get_artifact_path(reader, artifact_name)

    return JLD2.jldopen(path, "r") do file
        if !haskey(file, artifact_name)
            error("artifact file $(path) does not contain dataset $(artifact_name)")
        end
        file[artifact_name]
    end
end

artifact_path(entry::AbstractString, artifact_name::AbstractString, index_path::AbstractString) =
    String(entry)

function artifact_path(entry::AbstractDict, artifact_name::AbstractString, index_path::AbstractString)
    if !haskey(entry, "path")
        error("artifact $(artifact_name) metadata in $(index_path) does not contain a path")
    end

    path = entry["path"]
    path isa AbstractString || error(
        "artifact $(artifact_name) path in $(index_path) must be a string",
    )
    return String(path)
end

function artifact_path(entry, artifact_name::AbstractString, index_path::AbstractString)
    error("artifact $(artifact_name) entry in $(index_path) must be a path string or metadata table")
end

function run_index_from_input(index::Integer)
    index < 1 && error("run index must be positive")
    return BigInt(index)
end

function run_index_from_input(index::AbstractString)
    stripped = strip(index)
    isempty(stripped) && error("run index string must not be empty")
    is_ascii_digits(stripped) || error("run index string must contain only digits")
    return run_index_from_input(parse(BigInt, stripped))
end

is_ascii_digits(value::AbstractString) =
    !isempty(value) && all(character -> '0' <= character <= '9', value)
