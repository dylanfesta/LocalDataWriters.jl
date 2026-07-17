struct LocalDataReader
    parent_data_dir::String
    data_dir::String
    index::String
end

"""
    LocalDataReader(parent_data_dir, index; data_id_width = 3)

Create a reader for an existing run directory.

`index` may be an integer (`1`) or a digit string (`"001"` or `"1"`). It is
normalized to the width selected with `data_id_width`, which defaults to the
three-digit run id used by [`LocalDataWriter`](@ref). `data_id_width` must be at
least one. The constructor errors if the target run directory is absent.
"""
function LocalDataReader(
    parent_data_dir::AbstractString,
    index::Union{Integer,AbstractString};
    data_id_width::Integer = 3,
)
    data_id_width >= 1 || throw(ArgumentError("data_id_width must be at least 1"))
    parent_dir = abspath(parent_data_dir)
    run_id = run_id_from_index(index, data_id_width)
    run_dir = joinpath(parent_dir, run_id)

    if !isdir(run_dir)
        error("run directory does not exist at $(run_dir)")
    end

    return LocalDataReader(parent_dir, run_dir, run_id)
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
    read_artifact(reader::LocalDataReader, name)

Read an artifact listed in `artifacts.toml` from its JLD2 file.

This method errors if `artifacts.toml`, the named artifact entry, or the JLD2
file is absent. Artifact entries written by current versions are metadata
tables with a `path` field; older plain-string path entries are still accepted.
"""
function read_artifact(reader::LocalDataReader, name::Union{AbstractString,Symbol})
    artifact_name = artifact_name_string(name)
    index_path = artifacts_file(reader)

    if !isfile(index_path)
        error("artifacts.toml does not exist at $(index_path)")
    end

    index = TOML.parsefile(index_path)
    artifacts = get_artifacts_table(index)

    if !haskey(artifacts, artifact_name)
        error("artifact $(artifact_name) is not listed in $(index_path)")
    end

    path = artifact_path(artifacts[artifact_name], artifact_name, index_path)
    if !isfile(path)
        error("artifact file does not exist at $(path)")
    end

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

function run_id_from_index(index::Integer, data_id_width::Integer = 3)
    index < 1 && error("run index must be positive")
    return lpad(index, data_id_width, '0')
end

function run_id_from_index(index::AbstractString, data_id_width::Integer = 3)
    stripped = strip(index)
    isempty(stripped) && error("run index string must not be empty")
    all(isdigit, stripped) || error("run index string must contain only digits")
    return run_id_from_index(parse(Int, stripped), data_id_width)
end
