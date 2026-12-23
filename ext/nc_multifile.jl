# NCDatasets.jl provides support for loading multiple NetCDF files along a
# single dimension with the `NCDataset` constructor and `aggdim` keyword
# argument. However, their implementation is slow, as every read requires
# O(number of files) library calls. As a result, we implement our reader for
# reading multiple NetCDF files.
#
# Indexing `ds[varname]` looks up the variable in every file of the multi-file
# dataset
# (https://github.com/JuliaGeo/CommonDataModel.jl/blob/a6ea7925f900a7b4c4781fa76638da8ea3fad6bf/src/multifile.jl#L282),
# and reading from the result calls `size`, a library call, on the variable of
# every file
# (https://github.com/JuliaGeo/CommonDataModel.jl/blob/a6ea7925f900a7b4c4781fa76638da8ea3fad6bf/src/CatArrays.jl#L136-L150).
# This was checked with NCDatasets 0.14.8 (CommonDataModel 0.3.10) and 0.14.16
# (CommonDataModel 0.4.4).

"""
    MultiFileVariable

A variable of a `MultiFileDataset` which includes the variable in each file,
joined along the dimension at `aggdim_index` when there is more than one.
"""
struct MultiFileVariable{V, N}
    """The variable in each file, in file order, or only in the first file when
    not joined"""
    variables::Vector{V}

    """The names of the dimensions of the variable"""
    dim_names::NTuple{N, String}

    """The position of `aggdim` in `dim_names`, or 0 if not joined"""
    aggdim_index::Int

    """The index along `aggdim` of the first entry of each file"""
    first_indices::Vector{Int}
end

"""
    dimnames(v::MultiFileVariable)

Return the names of the dimensions of `v`.
"""
function dimnames(v::MultiFileVariable)
    return v.dim_names
end

"""
    Base.Array(v::MultiFileVariable)

Return an array of `v` if `v` comes from one file.
"""
function Base.Array(v::MultiFileVariable)
    return Array(only(v.variables))
end

"""
    Base.getindex(v::MultiFileVariable, indices...)

Read `v` at `indices`.

!!! note "One index along `aggdim`"
    For a joined variable, the index along `aggdim` must be a single integer,
    so each read comes from one file. Unlike NCDatasets, ranges and `:` along
    `aggdim` are not supported. This is enough for `NCFileReader`, which joins
    files along time and reads one date at a time.
"""
function Base.getindex(v::MultiFileVariable, indices...)
    # If `v` is from one file or there is no `aggdim` dimension, then index the
    # variable directly
    length(v.variables) == 1 && return only(v.variables)[indices...]
    index = indices[v.aggdim_index]::Integer

    # Convert the global indices to the file holding them and its local indices
    file_index = searchsortedlast(v.first_indices, index)
    index_in_file = index - v.first_indices[file_index] + 1
    local_indices = ntuple(length(indices)) do i
        i == v.aggdim_index ? index_in_file : indices[i]
    end
    return v.variables[file_index][local_indices...]
end

"""
    MultiFileDataset

A struct consisting of the `NCDataset`s opened from `file_paths`, aggregated
along `aggdim`, and their `variables`.
"""
struct MultiFileDataset
    """A vector of `NCDataset`s in order along `aggdim`"""
    datasets::Vector{NCDatasets.NCDataset}

    """The dimension to aggregate along, or `nothing` if it is a single file"""
    aggdim::Union{Nothing, String}

    """Cache of the variables built so far by `getindex`, keyed by name"""
    variables::Dict{String, MultiFileVariable}
end

"""
    MultiFileDataset(file_paths; aggdim = nothing)

Create a `MultiFileDataset` by opening each file path in `file_paths` as an
`NCDataset`.

If a file fails to open, or `aggdim` is not a dimension of the first file, the
files opened so far are closed before the error is rethrown.
"""
function MultiFileDataset(file_paths; aggdim = nothing)
    # Initialize an empty dataset
    ds = MultiFileDataset(
        NCDatasets.NCDataset[],
        aggdim,
        # This is populated by getindex
        Dict{String, MultiFileVariable}(),
    )
    try
        for path in file_paths
            push!(ds.datasets, NCDatasets.NCDataset(path))
        end
        isnothing(aggdim) ||
            aggdim in keys(first(ds.datasets).dim) ||
            error("$aggdim is not a dimension of $(first(file_paths))")
    catch
        close(ds)
        rethrow()
    end
    return ds
end

"""
    Base.keys(ds::MultiFileDataset)

Return the names of the variables in the first file of `ds`.

These include coordinate variables, such as `"time"`, `"lon"` and `"lat"`, and
data variables, such as `"lai_hv"`.
"""
function Base.keys(ds::MultiFileDataset)
    return keys(first(ds.datasets))
end

function Base.getindex(ds::MultiFileDataset, varname::AbstractString)
    # This builds the MultiFileVariable when we first need it and caches the
    # result
    return get!(ds.variables, varname) do
        variables = [dataset[varname] for dataset in ds.datasets]
        dim_names = NCDatasets.dimnames(first(variables))
        aggdim_index = findfirst(==(ds.aggdim), dim_names)
        isnothing(aggdim_index) &&
            return MultiFileVariable(variables[1:1], dim_names, 0, [1])

        # Check all dimensions other than `aggdim` are consistent across files
        allequal(
            (NCDatasets.dimnames(v), deleteat!(collect(size(v)), aggdim_index))
            for v in variables
        ) || error(
            "$varname does not have the same dimensions in all of $(NCDatasets.path.(ds.datasets))",
        )

        # Find where each file starts along `aggdim`, for converting indices
        sizes = [size(v, aggdim_index) for v in variables]
        first_indices = cumsum([1; sizes[1:(end - 1)]])
        return MultiFileVariable(
            variables,
            dim_names,
            aggdim_index,
            first_indices,
        )
    end
end

"""
    Base.close(ds::MultiFileDataset)

Close `ds` by closing all datasets in `ds`.

If closing a file throws, the remaining files are still closed, and then the
first error is thrown.
"""
function Base.close(ds::MultiFileDataset)
    first_error = nothing
    for dataset in ds.datasets
        try
            close(dataset)
        catch err
            isnothing(first_error) && (first_error = err)
        end
    end
    isnothing(first_error) || throw(first_error)
    return nothing
end

"""
    read_available_dates(ds::MultiFileDataset, time_dim)

Return the available dates of `ds`.
"""
function read_available_dates(ds::MultiFileDataset, time_dim)
    return reduce(
        vcat,
        [read_available_dates(d, time_dim) for d in ds.datasets],
    )
end
