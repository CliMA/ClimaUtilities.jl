module StencilRegridderExt

import ClimaComms
import ClimaCore

import ClimaUtilities.Regridders
import ClimaUtilities.Utils: isequispaced
import ClimaUtilities.InterpolationMethods:
    NearestNeighbor,
    LinearInterpolation,
    Throw,
    Flat,
    Linear,
    Periodic,
    extrapolation_bc

const SupportedBC = Union{Throw, Flat, Linear, Periodic}
const SupportedMethod =
    Union{LinearInterpolation{<:SupportedBC}, NearestNeighbor{<:SupportedBC}}

struct StencilRegridder{
    SPACE <: ClimaCore.Spaces.AbstractSpace,
    FIELD <: ClimaCore.Fields.Field,
    IM <: Tuple,
    AX <: Tuple,
    C <: Union{Nothing, Tuple},
    S <: AbstractArray,
} <: Regridders.AbstractRegridder

    """ClimaCore.Space where the output Field will be defined"""
    target_space::SPACE

    """ClimaCore.Field of physical coordinates over which the data will be interpolated"""
    coordinates::FIELD

    """Tuple with one interpolation method (and its boundary condition) per dimension of the
    data"""
    interpolation_method::IM

    """Tuple with the description of each dimension of the data used in the stencils"""
    axes::AX

    """Indices of the column of 3D data regridded onto Z-only spaces (`nothing` for other
    spaces)"""
    column::C

    """Array with the element type and size of the data: the device array that the data is
    copied to on GPUs, and the data given to the constructor on CPUs"""
    source::S
end

# Longitude comes first because the CF conventions put it first in files
_point_tuple(pt::ClimaCore.Geometry.LatLongZPoint) = (pt.long, pt.lat, pt.z)
_point_tuple(pt::ClimaCore.Geometry.LatLongPoint) = (pt.long, pt.lat)
_point_tuple(pt::ClimaCore.Geometry.XYZPoint) = (pt.x, pt.y, pt.z)
_point_tuple(pt::ClimaCore.Geometry.ZPoint) = (pt.z,)

_default_bcs(::Type{<:ClimaCore.Geometry.LatLongPoint}) = (Periodic(), Flat())
_default_bcs(::Type{<:ClimaCore.Geometry.LatLongZPoint}) =
    (Periodic(), Flat(), Throw())
_default_bcs(::Type{<:ClimaCore.Geometry.XYZPoint}) = (Flat(), Flat(), Throw())
_default_bcs(::Type{<:ClimaCore.Geometry.ZPoint}) = (Throw(),)
_default_bcs(_) =
    error("Only lat-long, lat-long-z, x-y-z, and z spaces are supported")

_longitude_index(::Type{<:ClimaCore.Geometry.LatLongPoint}) = 1
_longitude_index(::Type{<:ClimaCore.Geometry.LatLongZPoint}) = 1
_longitude_index(_) = nothing

"""
    StencilRegridder(target_space::ClimaCore.Spaces.AbstractSpace,
                     data,
                     dimensions
                     [; interpolation_method,
                        dim_names::Union{Nothing, Tuple}])

An online regridder that interpolates gridded data with one-dimensional stencils.

The regridder is built for data with the element type and size of `data`, defined on
`dimensions` (a tuple with the coordinates along each dimension of `data`). Only the values
of the data can change from one call to `regrid` to the next: data with another element type
or size is an error. The values of `data` given here are not used.

Currently, `StencilRegridder` is implemented for LatLong, LatLongZ, XYZ, and Z spaces. Along
each dimension of the input data, it finds the neighbors of each target point and their
weights (a stencil). The value at the target point is the weighted sum of the data at the
corners of the stencils. This is computed with a broadcast over the target space, so it runs
on the device of the space. On GPUs, the input data is copied to a device array with its own
element type, allocated once, and converted to the floating-point type of the space in the
weighted sum.

Each dimension of the input data can be monotonically increasing or decreasing. Decreasing
dimensions are handled in the stencils, so the data is used as stored.

`StencilRegridder` is MPI compatible in the simplest possible way: each MPI process has the
entire input data and computes the values at its own points.

`StencilRegridder` only requires `ClimaCore`.

Keyword arguments
=================

The optional keyword argument `interpolation_method` is a tuple with one method for each
dimension, either `LinearInterpolation` or `NearestNeighbor`. Each method carries the
boundary condition for its dimension, one of `Throw()`, `Flat()`, `Linear()` (linear
extrapolation), or `Periodic()`. When given a single method, it is used for all the
dimensions. These methods and boundary conditions are defined in
`ClimaUtilities.InterpolationMethods` (and are the same ones used by the
`TimeVaryingInputs`). The default is linear interpolation with periodic boundary
conditions for longitude, flat for latitude, x, and y, and throwing errors for z. For
example, the default for LatLongZ spaces is
```julia
import ClimaUtilities.InterpolationMethods:
    LinearInterpolation, Periodic, Flat, Throw
interpolation_method = (
    LinearInterpolation(Periodic()),
    LinearInterpolation(Flat()),
    LinearInterpolation(Throw()),
)
```

When the data has fewer dimensions than the space (e.g., 2D data on a LatLongZ surface
space), the first methods are used.

`NearestNeighbor` takes the value at the closest point. When the target point is exactly
halfway between two points, it takes the one with the larger coordinate, as
`Interpolations.Constant()` does. With `Linear()` boundary conditions along several
dimensions, points outside of the data along more than one of them are extrapolated
multilinearly.

The optional keyword argument `dim_names` provides dimension names for the input data
(e.g., ("lon", "lat", "z")). It identifies the vertical dimension of 3D data on Z-only
spaces.

!!! note "Centers of cells heuristic for longitude dimension"
    For the longitude dimension, the points along the dimension can either
    represent the centers of cells or the edges of cells.
    `StencilRegridder` automatically detects whether the points represent
    the centers of cells or the edges of cells by checking if the dimension is
    equispaced and spans all 360 degrees. When this condition is met and a
    periodic boundary condition is used, then the points are treated as the
    centers of cells.
"""
function Regridders.StencilRegridder(
    target_space::ClimaCore.Spaces.AbstractSpace,
    data,
    dimensions;
    interpolation_method = nothing,
    dim_names::Union{Nothing, Tuple} = nothing,
)
    size(data) == map(length, dimensions) || error(
        "The data has size $(size(data)), but the dimensions have lengths $(map(length, dimensions))",
    )
    coordinates = ClimaCore.Fields.coordinate_field(target_space)
    coord_type = eltype(coordinates)
    defaults = map(LinearInterpolation, _default_bcs(coord_type))
    if isnothing(interpolation_method)
        interpolation_method = defaults
    elseif !(interpolation_method isa Tuple)
        interpolation_method = map(_ -> interpolation_method, defaults)
    end
    all(m -> m isa SupportedMethod, interpolation_method) || error(
        "StencilRegridder supports LinearInterpolation and NearestNeighbor with Throw, Flat, Linear, or Periodic boundary conditions, got $interpolation_method",
    )

    column, dimensions = _column(coord_type, dimensions, dim_names)
    N = length(dimensions)
    length(interpolation_method) >= N || error(
        "StencilRegridder has $(length(interpolation_method)) interpolation methods, but the data has $N dimensions",
    )
    length(defaults) >= N || error(
        "Cannot regrid $N-dimensional data onto a space with $coord_type coordinates",
    )
    methods = ntuple(d -> interpolation_method[d], Val(N))

    FT = ClimaCore.Spaces.undertype(target_space)
    AT = ClimaComms.array_type(target_space)
    lon_index = _longitude_index(coord_type)
    # Mapping over the methods keeps the reductions in the bounds checks uncompiled when no
    # dimension uses Throw
    axes = map(dimensions, methods, ntuple(identity, Val(N))) do dim, method, d
        reversed = !issorted(dim)
        knots = FT.(reversed ? reverse(dim) : dim)
        issorted(knots) || error(
            "Each dimension must be monotonically increasing or decreasing",
        )
        _check_bounds(knots, method, coordinates, d)
        return _axis(AT, knots, reversed, method, d == lon_index)
    end
    # On CPUs, this is `data` itself
    source = convert(AT, data)
    return StencilRegridder(
        target_space,
        coordinates,
        methods,
        axes,
        column,
        source,
    )
end

"""
    regrid(regridder::StencilRegridder, data)::Field

Regrid `data`, which has the element type and size of the data given to the constructor of
`regridder`, to the `target_space` in `regridder`.

This function allocates the output Field.
"""
function Regridders.regrid(regridder::StencilRegridder, data)
    FT = ClimaCore.Spaces.undertype(regridder.target_space)
    output = ClimaCore.Fields.Field(FT, regridder.target_space)
    Regridders.regrid!(output, regridder, data)
    return output
end

"""
    regrid!(output, regridder::StencilRegridder, data)

Regrid `data` as `regrid` does, and store the result in `output`.
"""
function Regridders.regrid!(output, regridder::StencilRegridder, data)
    (; source, column, axes, interpolation_method) = regridder
    data isa AbstractArray{eltype(source)} && size(data) == size(source) ||
        error(
            "StencilRegridder was constructed for data with element type $(eltype(source)) and size $(size(source)), got $(eltype(data)) and $(size(data))",
        )
    on_cpu =
        ClimaComms.device(regridder.target_space) isa
        ClimaComms.AbstractCPUDevice
    device_data = on_cpu ? data : copyto!(source, data)
    src = isnothing(column) ? device_data : view(device_data, column...)
    interpolate(coord) = _interpolate(coord, src, axes, interpolation_method)
    output .= interpolate.(regridder.coordinates)
    return nothing
end

"""
    _column(coord_type, dimensions, dim_names)

Return the indices of the column of the data that is regridded and its dimensions.

For Z-only spaces with 3D data, this is the column at the center of the horizontal domain.
The column is `nothing` for all the other spaces.
"""
function _column(coord_type, dimensions, dim_names)
    coord_type <: ClimaCore.Geometry.ZPoint && length(dimensions) == 3 ||
        return nothing, dimensions
    z_idx = _vertical_index(dim_names)
    column = ntuple(3) do d
        d == z_idx && return Colon()
        return round(Int, length(dimensions[d]) / 2 + 0.5)
    end
    return column, (dimensions[z_idx],)
end

function _vertical_index(dim_names)
    if isnothing(dim_names)
        @warn """dim_names not provided to StencilRegridder for \
            Z-only space with 3D input data. Assuming dimensions are ordered \
            as (lon, lat, z). To avoid this assumption and potential incorrect \
            results, provide dim_names when creating the regridder."""
        return 3
    end
    z_names = ("z", "lev", "level", "plev", "height", "altitude")
    z_idx = findfirst(name -> name in z_names, dim_names)
    isnothing(z_idx) && error(
        "Could not identify vertical dimension in $dim_names. Expected one of: $z_names",
    )
    return z_idx
end

"""
    _check_bounds(knots, method, coordinates, d)

Throw an error if a target point is outside of the data along dimension `d` when its
boundary condition is `Throw`.
"""
function _check_bounds(knots, method, coordinates, d)
    extrapolation_bc(method) isa Throw || return nothing
    component = coord -> _point_tuple(coord)[d]
    cmin, cmax =
        minimum(component, coordinates), maximum(component, coordinates)
    lo, hi = first(knots), last(knots)
    lo <= cmin && cmax <= hi || throw(
        DomainError(
            (cmin, cmax),
            "The target coordinates along dimension $d span [$cmin, $cmax], which is not contained in the data range [$lo, $hi]",
        ),
    )
    return nothing
end

"""
    _axis(AT, knots, reversed, method, is_longitude)

Return the description of one dimension used in the stencils: the increasing `knots` on the
device, whether the data is stored in reverse order, and the upper end of the periodic
domain.
"""
function _axis(AT, knots, reversed, method, is_longitude)
    method isa LinearInterpolation &&
        length(knots) < 2 &&
        error("Linear interpolation needs at least two points per dimension")
    upper = last(knots)
    if extrapolation_bc(method) isa Periodic &&
       is_longitude &&
       _is_cell_centered(knots)
        upper += knots[begin + 1] - knots[begin]
    end
    return (; knots = AT(knots), upper, reversed)
end

_is_cell_centered(knots) =
    length(knots) > 1 &&
    last(knots) - first(knots) + (knots[begin + 1] - knots[begin]) ≈ 360 &&
    isequispaced(knots)

@inline function _interpolate(
    coord,
    src,
    axes::NTuple{N, Any},
    methods::NTuple{N, Any},
) where {N}
    x = _point_tuple(coord)
    stencils = map(_stencil, ntuple(d -> x[d], Val(N)), axes, methods)
    FT = eltype(first(axes).knots)
    return _weighted_sum(FT, src, stencils)
end

# A stencil is either the index of the nearest point, or `(i1, i2, w)` for the value
# `(1 - w) * data[i1] + w * data[i2]`. Indices refer to the data, which might be stored in
# reverse order.

@inline _stencil(x, axis, method) =
    _stencil(x, axis, method, extrapolation_bc(method))

@inline function _stencil(x, axis, method, ::Periodic)
    (; knots, upper) = axis
    lower = @inbounds knots[begin]
    x = mod(x - lower, upper - lower) + lower
    x > @inbounds(knots[end]) && return _seam_stencil(x, axis, method)
    return _interior_stencil(x, axis, method)
end

@inline function _stencil(x, axis, method, ::Flat)
    (; knots) = axis
    x = clamp(x, @inbounds(knots[begin]), @inbounds(knots[end]))
    return _interior_stencil(x, axis, method)
end

# Points outside of the data are already excluded for Throw, and are extrapolated with the
# outermost stencil for Linear
@inline _stencil(x, axis, method, ::Union{Throw, Linear}) =
    _interior_stencil(x, axis, method)

@inline function _interior_stencil(x, axis, ::LinearInterpolation)
    (; knots) = axis
    n = length(knots)
    i = clamp(searchsortedfirst(knots, x, Base.Order.Forward) - 1, 1, n - 1)
    @inbounds w = (x - knots[i]) / (knots[i + 1] - knots[i])
    return (_data_index(axis, i), _data_index(axis, i + 1), w)
end

# Ties go to the point with the larger coordinate
@inline function _interior_stencil(x, axis, ::NearestNeighbor)
    (; knots) = axis
    n = length(knots)
    i = searchsortedfirst(knots, x, Base.Order.Forward) - 1
    i < 1 && return _data_index(axis, 1)
    i == n && return _data_index(axis, n)
    closer_to_i = @inbounds x - knots[i] < knots[i + 1] - x
    return _data_index(axis, closer_to_i ? i : i + 1)
end

# Between the last point and `upper`, which is identified with the first point
@inline function _seam_stencil(x, axis, ::LinearInterpolation)
    (; knots, upper) = axis
    n = length(knots)
    last_knot = @inbounds knots[n]
    w = (x - last_knot) / (upper - last_knot)
    return (_data_index(axis, n), _data_index(axis, 1), w)
end

@inline function _seam_stencil(x, axis, ::NearestNeighbor)
    (; knots, upper) = axis
    n = length(knots)
    closer_to_last = x - @inbounds(knots[n]) < upper - x
    return _data_index(axis, closer_to_last ? n : 1)
end

@inline _data_index(axis, i) = axis.reversed ? length(axis.knots) + 1 - i : i

# Combine the stencils one dimension at a time, starting from the first. The index keeps its
# length (new entries are appended and the oldest dropped) so that the recursion is inferred.
@inline _weighted_sum(::Type{FT}, src, stencils) where {FT} =
    _weighted_sum(FT, src, stencils, ntuple(_ -> 0, length(stencils)))
@inline _weighted_sum(::Type{FT}, src, ::Tuple{}, index) where {FT} =
    FT(@inbounds src[index...])
@inline _weighted_sum(::Type{FT}, src, stencils, index) where {FT} =
    _weighted_sum(
        FT,
        src,
        Base.tail(stencils),
        Base.tail(index),
        first(stencils),
    )
@inline _weighted_sum(::Type{FT}, src, stencils, index, i::Integer) where {FT} =
    _weighted_sum(FT, src, stencils, (index..., i))
@inline function _weighted_sum(
    ::Type{FT},
    src,
    stencils,
    index,
    (i1, i2, w)::Tuple,
) where {FT}
    v1 = _weighted_sum(FT, src, stencils, (index..., i1))
    v2 = _weighted_sum(FT, src, stencils, (index..., i2))
    return (1 - w) * v1 + w * v2
end

end
