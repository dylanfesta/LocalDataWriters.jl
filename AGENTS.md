# Agent Protocol - LocalDataWriter.jl

This is a lightweight Julia package to be used in scientific simulations
that simplifies and automates the definition of a parameter set and the
saving of simulation outputs.

## Julia Style

- Emojis are good 🙏 🚀 🌌 (all of them). Feel free to include them in comments 
  and printed text. Do not remove them unless requested.
- Write small functions with one clear responsibility.
- Prefer Julia multiple dispatch over large conditional branches
- Use mutating functions with a `!` suffix and return `nothing` unless there is
  a clear reason to return a value.
- Keep public names, struct fields, and function signatures boring and explicit.
- Favor deterministic behavior in tests and examples. 

## Repository layout

- `src/LocalDataWriters.jl`: top-level module, exports, and includes.
- `src/...`: [major subsystem and responsibility].
- `test/`: package tests, entered through `test/runtests.jl`.
- `docs/`: Documenter.jl environment and manual.

## Development environment

Use the repository environment and do not rely on the user's global Julia
environment or `startup.jl`.

```bash
julia --project=. --startup-file=no -e \
  'using Pkg; Pkg.instantiate()'
```

Do not run `Pkg.update()` or rewrite a manifest merely to prepare the
environment.

The minimum supported Julia version is defined by `[compat]` in
`Project.toml`. Do not introduce syntax or APIs newer than that version.

## Tests

Run the full suite for changes to code, public interfaces, dependencies, etc.

```bash
julia --project=. --startup-file=no -e \
  'using Pkg; Pkg.test()'
```

Do not weaken, delete, or substantially relax existing tests merely to obtain a
passing result.

Tests involving randomness must use an explicit RNG and deterministic seed.
Use approximate comparisons only with tolerances justified by the algorithm.

## Formatting and documentation

Do not apply repository-wide formatting as part of an unrelated change.

Build the documentation with:

```bash
julia --project=docs --startup-file=no docs/make.jl
```

Add or update docstrings and manual pages for changes to public behavior.

## Julia coding conventions

- Preserve generic numeric behavior where the algorithm permits it.
- Avoid unnecessary assumptions of `Float64`, `Int`, `Vector`, or `Matrix`.
- Use parametric concrete fields rather than abstractly typed struct fields.
- Accept `AbstractArray` only when implementations genuinely support its
  possible storage and indexing models.
- Preserve caller numeric types where practical.
- Use explicit RNG arguments for stochastic algorithms.
- Follow Julia's `!` convention for functions that mutate arguments.
- Prefer dispatch and small methods over large type-switching conditionals.
- Avoid type piracy and overly broad methods on Base functions.
- Do not add global mutable state.
- Check type stability and allocations when modifying hot paths.

## Dependencies and extensions

- Keep core dependencies minimal.
- Add compat bounds for new dependencies.
- Do not change dependencies or compat bounds unless required by the task.
- Test extension loading independently when modifying optional integrations.

## Public API

Treat exported names and documented public names as supported API.

- Do not export internal helpers for convenience.
- Do not make breaking API changes without explicit approval.
- Public behavior changes require tests and documentation.
- Preserve serialized formats and result structures unless a migration is part
  of the requested change.

## Change discipline

- Preserve unrelated working-tree changes.
- Keep diffs focused on the requested task.
- Do not edit generated files directly.
- Do not commit, push, tag, or release unless explicitly requested.
- Report the validation commands run and any checks that could not be run.
