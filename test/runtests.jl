using Dates
using LocalDataWriters
using Test
using TOML

@testset "LocalDataWriter constructor" begin
    mktempdir() do tmp
        parent_dir = joinpath(tmp, "tempdata_localwriter")
        script_path = joinpath(tmp, "example_script.jl")
        write(script_path, "x = 1\n")

        timestamp = DateTime(2026, 6, 30, 12, 34, 56)
        writer = LocalDataWriter(
            parent_dir;
            script_path,
            timestamp,
        )

        @test writer.parent_data_dir == abspath(parent_dir)
        @test basename(writer.data_dir) == "001"
        @test writer.timestamp == timestamp
        @test writer.data_id_width == 3
        @test isdir(writer.data_dir)

        snapshot_path = joinpath(writer.data_dir, "20260630_123456_example_script.jl")
        @test read(snapshot_path, String) == "x = 1\n"

        metadata = TOML.parsefile(joinpath(writer.data_dir, "metadata.toml"))
        @test metadata["run"]["run_id"] == "001"
        @test metadata["run"]["data_dir"] == writer.data_dir
        @test metadata["script"]["path"] == abspath(script_path)
        @test metadata["script"]["snapshot_path"] == snapshot_path
        @test !haskey(metadata, "parameters")

        verbose_writer = @test_logs (
            :info,
            "LocalDataWriter created run",
        ) (:warn, "Git repository not found") begin
            LocalDataWriter(parent_dir; script_path, timestamp)
        end
        @test basename(verbose_writer.data_dir) == "002"

        quiet_writer = @test_logs begin
            LocalDataWriter(parent_dir; script_path, timestamp, verbose = false)
        end
        @test basename(quiet_writer.data_dir) == "003"

        wide_parent_dir = joinpath(tmp, "tempdata_wide_ids")
        wide_writer = LocalDataWriter(wide_parent_dir; data_id_width = 5)
        @test basename(wide_writer.data_dir) == "00001"
        @test wide_writer.data_id_width == 5
        @test LocalDataReader(wide_parent_dir, 1).data_dir == wide_writer.data_dir

        @test_throws ArgumentError LocalDataWriter(
            joinpath(tmp, "tempdata_invalid_width");
            data_id_width = 0,
        )
        @test_throws MethodError LocalDataWriter()
        @test_throws ArgumentError LocalDataWriter("relative/data")
    end
end

@testset "Git lookup directory" begin
    mktempdir() do tmp
        repository_dir = joinpath(tmp, "repository")
        script_dir = joinpath(repository_dir, "scripts")
        mkpath(script_dir)
        run(`git -C $repository_dir init --quiet`)

        script_path = joinpath(script_dir, "simulation.jl")
        write(script_path, "nothing\n")

        from_script = LocalDataWriter(
            joinpath(tmp, "data_from_script");
            script_path,
        )
        script_metadata = TOML.parsefile(joinpath(from_script.data_dir, "metadata.toml"))
        @test script_metadata["git"]["root"] == repository_dir

        from_override = LocalDataWriter(
            joinpath(tmp, "data_from_override");
            script_path = nothing,
            git_dir = script_dir,
        )
        override_metadata = TOML.parsefile(joinpath(from_override.data_dir, "metadata.toml"))
        @test override_metadata["git"]["root"] == repository_dir
    end
end

@testset "Git metadata with substring paths" begin
    mktempdir() do tmp
        repository_dir = joinpath(tmp, "repository with spaces")
        mkpath(repository_dir)
        run(`git -C $repository_dir init --quiet`)
        tracked_path = joinpath(repository_dir, "tracked.txt")
        write(tracked_path, "initial\n")
        run(`git -C $repository_dir add tracked.txt`)
        run(`git -C $repository_dir -c user.name=Test -c user.email=test@example.com commit --quiet -m initial`)

        root = strip(repository_dir * "\n")
        @test root isa SubString{String}
        commit = strip(read(`git -C $repository_dir rev-parse HEAD`, String))
        branch = strip(read(`git -C $repository_dir branch --show-current`, String))
        @test LocalDataWriters.git_read(["rev-parse", "HEAD"], root) == commit
        @test LocalDataWriters.git_success(["diff", "--quiet"], root)

        metadata = LocalDataWriters.git_metadata(root)
        @test metadata["root"] == repository_dir
        @test metadata["commit"] == commit
        @test metadata["branch"] == branch
        @test metadata["dirty"] === false

        write(tracked_path, "modified\n")
        @test !LocalDataWriters.git_success(["diff", "--quiet"], root)
        @test LocalDataWriters.git_metadata(root)["dirty"] === true
        run(`git -C $repository_dir add tracked.txt`)
        @test LocalDataWriters.git_metadata(root)["dirty"] === true
    end
end

@testset "reader run directory discovery" begin
    mktempdir() do tmp
        parent_dir = joinpath(tmp, "runs")
        mkpath(joinpath(parent_dir, "00003"))
        mkpath(joinpath(parent_dir, "notes"))

        reader = LocalDataReader(parent_dir, 3)
        @test reader.index == "00003"
        @test reader.data_dir == joinpath(parent_dir, "00003")
        @test LocalDataReader(parent_dir, "003").data_dir == reader.data_dir

        mkpath(joinpath(parent_dir, "03"))
        ambiguity = try
            LocalDataReader(parent_dir, 3)
            nothing
        catch error
            error
        end
        @test ambiguity isa ErrorException
        @test occursin("ambiguous run directories", sprint(showerror, ambiguity))
        @test occursin("03, 00003", sprint(showerror, ambiguity))
    end
end

@testset "parameter files" begin
    mktempdir() do tmp
        writer = LocalDataWriter(joinpath(tmp, "tempdata_parameters"))

        parameter_path = write_parameters(
            writer,
            Dict(
                "noise" => 0.1,
                "neurons" => 12,
                "synapse" => Dict("w_ee" => 0.5, "w_ei" => -0.2),
            ),
        )

        @test basename(parameter_path) == "parameters.toml"
        @test parameter_path == joinpath(writer.data_dir, "parameters.toml")

        parameters = TOML.parsefile(parameter_path)
        @test parameters["noise"] == 0.1
        @test parameters["neurons"] == 12
        @test parameters["synapse"]["w_ee"] == 0.5

        @test_throws ErrorException write_parameters(writer, Dict("noise" => 0.2))

        overwrite_path = write_parameters(writer, Dict("noise" => 0.2); overwrite = true)
        @test overwrite_path == parameter_path
        @test TOML.parsefile(parameter_path) == Dict{String,Any}("noise" => 0.2)

        update_parameters(
            writer,
            Dict(
                "gain" => 3,
                "synapse" => Dict("w_ee" => 0.7),
            ),
        )

        updated_parameters = TOML.parsefile(parameter_path)
        @test updated_parameters["noise"] == 0.2
        @test updated_parameters["gain"] == 3
        @test updated_parameters["synapse"]["w_ee"] == 0.7

        missing_writer = LocalDataWriter(joinpath(tmp, "tempdata_missing_parameters"))
        @test_throws ErrorException update_parameters(missing_writer, Dict("noise" => 0.1))
    end
end

@testset "argument overrides" begin
    default_params = Dict(
        :n_exc => 10,
        :dt => 1.0e-3,
        :label => "baseline",
        :mode => :train,
        :use_noise => true,
        :rates => Float64[0.1, 0.2],
    )

    actual_params = update_from_args(
        default_params,
        [
            "--n_exc", "20",
            "--dt=0.002",
            "--label", "high_noise",
            "--mode", "test",
            "--use_noise", "false",
            "--rates=0.3,0.4,0.5",
        ],
    )

    @test actual_params !== default_params
    @test default_params[:n_exc] == 10
    @test actual_params[:n_exc] == 20
    @test actual_params[:dt] == 0.002
    @test actual_params[:label] == "high_noise"
    @test actual_params[:mode] == :test
    @test actual_params[:use_noise] == false
    @test actual_params[:rates] == [0.3, 0.4, 0.5]

    string_key_params = update_from_args(Dict("n_exc" => 10), ["--n_exc", "12"])
    @test string_key_params["n_exc"] == 12

    @test parse_cli_overrides(["--n_exc=11"], default_params)[:n_exc] == 11
    @test parse_cli_value("yes", false) == true
    @test parse_cli_value("a,b", String[]) == ["a", "b"]

    usage = IOBuffer()
    @test update_from_args(default_params, ["--help"]; io = usage, script_name = "run.jl") ===
          nothing
    @test occursin("Usage: julia run.jl", String(take!(usage)))

    @test_throws ArgumentError update_from_args(default_params, ["--missing", "1"])
    @test_throws ArgumentError update_from_args(default_params, ["n_exc", "1"])
    @test_throws ArgumentError update_from_args(default_params, ["--n_exc"])
    @test_throws ArgumentError update_from_args(default_params, ["--n_exc", "--dt"])
    @test_throws ArgumentError update_from_args(default_params, ["--use_noise", "maybe"])
    @test_throws ArgumentError update_from_args(Dict(:x => 1, "x" => 2), ["--x", "3"])
    @test_throws ArgumentError parse_cli_value("1,2", Any[])
end

@testset "artifacts and reader" begin
    mktempdir() do tmp
        parent_dir = joinpath(tmp, "tempdata_artifacts")
        timestamp = DateTime(2026, 6, 30, 12, 34, 56)
        writer = LocalDataWriter(parent_dir; timestamp)

        write_parameters(writer, Dict("noise" => 0.1, "neurons" => 12))

        rates = [0.1, 0.2, 0.3]
        rates_path = @add_artifact writer rates
        @test basename(rates_path) == "20260630_123456_rates.jld2"
        @test isabspath(rates_path)
        @test isfile(rates_path)

        matrix = [1 2; 3 4]
        summary = Dict("mean_rate" => 0.2, "sample_count" => length(rates))
        matrix_path, summary_path = @add_artifact writer matrix summary
        @test basename(matrix_path) == "20260630_123456_matrix.jld2"
        @test basename(summary_path) == "20260630_123456_summary.jld2"
        @test read_artifact(LocalDataReader(parent_dir, 1), "summary") == summary

        weight_matrix_path = add_artifact(writer, "weight_matrix", matrix)
        @test basename(weight_matrix_path) == "20260630_123456_weight_matrix.jld2"

        artifact_index = TOML.parsefile(joinpath(writer.data_dir, "artifacts.toml"))
        @test artifact_index["artifacts"]["rates"]["path"] == rates_path
        @test artifact_index["artifacts"]["rates"]["size_bytes"] == filesize(rates_path)
        @test artifact_index["artifacts"]["rates"]["size_human"] isa String
        @test !isempty(artifact_index["artifacts"]["rates"]["size_human"])
        @test artifact_index["artifacts"]["matrix"]["path"] == matrix_path
        @test artifact_index["artifacts"]["summary"]["path"] == summary_path
        @test artifact_index["artifacts"]["weight_matrix"]["path"] == weight_matrix_path
        @test artifact_index["artifacts"]["weight_matrix"]["size_bytes"] == filesize(weight_matrix_path)

        source_path = joinpath(tmp, "custom_output.h5")
        write(source_path, "custom HDF5-like contents")
        file_artifact_path = add_file_artifact(writer, abspath(source_path))
        @test basename(file_artifact_path) == "20260630_123456_custom_output.h5"
        @test read(file_artifact_path, String) == "custom HDF5-like contents"
        @test isfile(source_path)

        disposable_path = joinpath(tmp, "disposable.dat")
        write(disposable_path, "temporary output")
        renamed_path = add_file_artifact(
            writer,
            abspath(disposable_path);
            name = :simulation_result,
            delete_source = true,
        )
        @test basename(renamed_path) == "20260630_123456_simulation_result.dat"
        @test read(renamed_path, String) == "temporary output"
        @test !isfile(disposable_path)

        checksum_a = joinpath(tmp, "checksum_a.bin")
        checksum_b = joinpath(tmp, "checksum_b.bin")
        write(checksum_a, UInt8[0x00, 0xff, 0x42])
        write(checksum_b, UInt8[0x00, 0xff, 0x42])
        @test LocalDataWriters.files_have_same_checksum(checksum_a, checksum_b)
        write(checksum_b, UInt8[0x00, 0xff, 0x43])
        @test !LocalDataWriters.files_have_same_checksum(checksum_a, checksum_b)

        artifact_index = TOML.parsefile(joinpath(writer.data_dir, "artifacts.toml"))
        @test artifact_index["artifacts"]["custom_output"]["path"] == file_artifact_path
        @test artifact_index["artifacts"]["simulation_result"]["path"] == renamed_path

        duplicate_path = joinpath(tmp, "duplicate.h5")
        write(duplicate_path, "first")
        @test_throws ErrorException add_file_artifact(
            writer,
            abspath(duplicate_path);
            name = "custom_output",
        )
        @test isfile(duplicate_path)
        @test_throws ArgumentError add_file_artifact(writer, "relative.h5")
        @test_throws ErrorException add_file_artifact(writer, abspath(joinpath(tmp, "missing.h5")))

        @test_throws ErrorException add_artifact(writer, "rates", rates)

        overwritten_path = add_artifact(writer, "rates", [0.4, 0.5]; overwrite = true)
        @test overwritten_path == rates_path

        reader_from_int = LocalDataReader(parent_dir, 1)
        reader_from_string = LocalDataReader(parent_dir, "001")
        @test reader_from_int.data_dir == writer.data_dir
        @test reader_from_string.data_dir == writer.data_dir
        @test reader_from_int.index == "001"

        @test list_artifacts(reader_from_int) == [
            "custom_output",
            "matrix",
            "rates",
            "simulation_result",
            "summary",
            "weight_matrix",
        ]
        @test get_artifact_path(reader_from_int, "rates") == rates_path
        @test get_artifact_path(reader_from_int, :weight_matrix) == weight_matrix_path
        @test_throws ErrorException get_artifact_path(reader_from_int, "missing")

        parameters = read_parameters(reader_from_int)
        @test parameters["noise"] == 0.1
        @test parameters["neurons"] == 12

        @test read_artifact(reader_from_int, "rates") == [0.4, 0.5]
        @test read_artifact(reader_from_string, :weight_matrix) == matrix

        legacy_index = TOML.parsefile(joinpath(writer.data_dir, "artifacts.toml"))
        legacy_index["artifacts"]["rates"] = rates_path
        open(joinpath(writer.data_dir, "artifacts.toml"), "w") do io
            TOML.print(io, legacy_index; sorted = true)
        end
        @test read_artifact(reader_from_int, "rates") == [0.4, 0.5]

        LocalDataWriter(parent_dir)
        missing_reader = LocalDataReader(parent_dir, 2)
        @test isempty(list_artifacts(missing_reader))
        @test_throws ErrorException read_parameters(missing_reader)
        @test_throws ErrorException get_artifact_path(missing_reader, "rates")
        @test_throws ErrorException read_artifact(missing_reader, "rates")
        @test_throws ErrorException LocalDataReader(parent_dir, 3)
    end
end
