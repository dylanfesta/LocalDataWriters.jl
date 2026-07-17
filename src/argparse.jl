"""
    update_from_args(default_parameters, args; io = stdout, script_name = basename(PROGRAM_FILE))

Return a copy of `default_parameters` updated by command-line-style overrides
from `args`.

The parser accepts `--parameter value` and `--parameter=value`. A parameter is
valid only when its name is present in `default_parameters`; the returned
dictionary preserves the original key type (`:n_exc` stays a `Symbol`, `"n_exc"`
stays a `String`). Values are parsed from the corresponding default value type,
so `Dict(:n_exc => 10, :dt => 1e-3)` makes `--n_exc 20` an `Int` and
`--dt 0.002` a floating-point value.

Supported default value types are integers, floating-point numbers, booleans,
strings, symbols, and vectors of those values. Vector arguments are written as
comma-separated values, for example `--rates=0.1,0.2,0.3`.

Unknown parameters, missing values, ambiguous keys, and unparseable values throw
`ArgumentError`. If `args` contains `--help` or `-h`, usage is printed to `io`
and `nothing` is returned.

# Examples

```julia
defaults = Dict(:n_exc => 10, :dt => 1e-3, :use_noise => true)
parameters = update_from_args(defaults, ["--n_exc", "20", "--dt=0.002"])
```
"""
function update_from_args(
    default_parameters::AbstractDict,
    args::AbstractVector{<:AbstractString};
    io::IO = stdout,
    script_name::AbstractString = isempty(PROGRAM_FILE) ? "julia" : basename(PROGRAM_FILE),
)
    if has_help_arg(args)
        print_arg_usage(io, default_parameters; script_name)
        return nothing
    end

    parameters = copy(default_parameters)
    merge!(parameters, parse_cli_overrides(args, default_parameters))
    return parameters
end

"""
    parse_cli_overrides(args, default_parameters)

Parse command-line-style overrides from `args` using `default_parameters` as
the schema.

This is the lower-level parser used by [`update_from_args`](@ref). It returns a
dictionary containing only parameters that were present in `args`, with keys
matched to the keys in `default_parameters`.
"""
function parse_cli_overrides(
    args::AbstractVector{<:AbstractString},
    default_parameters::AbstractDict,
)
    has_help_arg(args) && return Dict{Any,Any}()

    overrides = Dict{Any,Any}()
    index = firstindex(args)

    while index <= lastindex(args)
        arg = args[index]

        flag, raw_value, step = if occursin("=", arg)
            split_flag_value(arg)
        else
            startswith(arg, "--") || throw(ArgumentError(
                "Expected an option beginning with --, got $(repr(arg))",
            ))
            index < lastindex(args) || throw(ArgumentError("Missing value for $(repr(arg))"))
            value = args[index + 1]
            startswith(value, "--") && throw(ArgumentError("Missing value for $(repr(arg))"))
            arg, value, 2
        end

        key = parameter_key(flag, default_parameters)
        overrides[key] = parse_cli_value(raw_value, default_parameters[key])
        index += step
    end

    return overrides
end

"""
    print_arg_usage([io], default_parameters; script_name = basename(PROGRAM_FILE))

Print a usage summary inferred from `default_parameters`.

Each default dictionary key becomes one valid `--parameter` flag, and each
default value shows the type that [`update_from_args`](@ref) will use for
parsing.
"""
function print_arg_usage(
    io::IO,
    default_parameters::AbstractDict;
    script_name::AbstractString = isempty(PROGRAM_FILE) ? "julia" : basename(PROGRAM_FILE),
)
    println(io, "Usage: julia $(script_name) [--parameter value ...]")
    println(io)
    println(io, "Parameters inferred from defaults:")

    for parameter in sort(collect(keys(default_parameters)); by = string)
        default_value = default_parameters[parameter]
        println(
            io,
            "  --$(parameter) <$(typeof(default_value))>  default=$(repr(default_value))",
        )
    end

    return nothing
end

print_arg_usage(default_parameters::AbstractDict; kwargs...) =
    print_arg_usage(stdout, default_parameters; kwargs...)

"""
    parse_cli_value(raw_value, default_value)
    parse_cli_value(raw_value, value_type::Type)

Parse `raw_value` according to `default_value` or `value_type`.

This utility backs [`update_from_args`](@ref). It throws `ArgumentError` when a
value cannot be parsed as the requested type.
"""
function parse_cli_value(raw_value::AbstractString, default_value)
    try
        return parse_cli_value(raw_value, typeof(default_value))
    catch err
        err isa ArgumentError && rethrow()
        throw(ArgumentError(
            "Could not parse $(repr(raw_value)) as $(typeof(default_value)): $(err)",
        ))
    end
end

function parse_cli_value(raw_value::AbstractString, default_values::AbstractVector)
    element_type = vector_cli_element_type(default_values)
    isempty(raw_value) && return element_type[]

    try
        return [parse_cli_value(strip(value), element_type) for value in split(raw_value, ",")]
    catch err
        err isa ArgumentError && rethrow()
        throw(ArgumentError(
            "Could not parse $(repr(raw_value)) as Vector{$(element_type)}: $(err)",
        ))
    end
end

parse_cli_value(raw_value::AbstractString, ::Type{T}) where {T<:Integer} =
    parse(T, raw_value)

parse_cli_value(raw_value::AbstractString, ::Type{T}) where {T<:AbstractFloat} =
    parse(T, raw_value)

parse_cli_value(raw_value::AbstractString, ::Type{<:AbstractString}) = String(raw_value)
parse_cli_value(raw_value::AbstractString, ::Type{Symbol}) = Symbol(raw_value)

function parse_cli_value(raw_value::AbstractString, ::Type{Bool})
    lowered = lowercase(strip(raw_value))

    if lowered in ("true", "t", "yes", "y", "1")
        return true
    elseif lowered in ("false", "f", "no", "n", "0")
        return false
    end

    throw(ArgumentError("Could not parse $(repr(raw_value)) as Bool"))
end

function parse_cli_value(raw_value::AbstractString, value_type::Type)
    throw(ArgumentError(
        "No command-line parser is defined for values of type $(value_type)",
    ))
end

has_help_arg(args::AbstractVector{<:AbstractString}) =
    any(arg -> arg in ("--help", "-h"), args)

function split_flag_value(arg::AbstractString)
    startswith(arg, "--") || throw(ArgumentError(
        "Expected an option beginning with --, got $(repr(arg))",
    ))

    parts = split(arg, "="; limit = 2)
    length(parts) == 2 && !isempty(parts[2]) || throw(ArgumentError(
        "Missing value for $(repr(parts[1]))",
    ))

    return parts[1], parts[2], 1
end

function parameter_key(flag::AbstractString, default_parameters::AbstractDict)
    startswith(flag, "--") || throw(ArgumentError(
        "Expected an option beginning with --, got $(repr(flag))",
    ))

    parameter = flag[3:end]
    isempty(parameter) && throw(ArgumentError("Parameter name in $(repr(flag)) is empty"))

    matches = [key for key in keys(default_parameters) if string(key) == parameter]

    if length(matches) == 1
        return matches[1]
    elseif length(matches) > 1
        throw(ArgumentError(
            "Parameter $(repr(flag)) is ambiguous because multiple default keys stringify to $(repr(parameter))",
        ))
    end

    valid_flags = join(sort(["--$(parameter)" for parameter in keys(default_parameters)]), ", ")
    throw(ArgumentError("Unknown parameter $(repr(flag)). Valid parameters are: $(valid_flags)"))
end

function vector_cli_element_type(default_values::AbstractVector)
    if !isempty(default_values)
        return typeof(first(default_values))
    end

    element_type = eltype(default_values)
    element_type === Any && throw(ArgumentError(
        "Cannot infer an element type for an empty Vector{Any} default",
    ))

    return element_type
end
