"""
    InterpolationMethods

Interpolation methods and boundary conditions shared by the `TimeVaryingInputs` (along time)
and the `StencilRegridder` (along space).

These objects are also available from `TimeVaryingInputs` (e.g.,
`TimeVaryingInputs.LinearInterpolation`).
"""
module InterpolationMethods

"""
    AbstractInterpolationMethod

Defines how to perform interpolation.

Not all the TimeVaryingInputs support all the interpolation methods (e.g., no interpolation
methods are supported when the given function is analytic).

`AbstractInterpolationMethod`s have to implement a `extrapolation_bc` field.
"""
abstract type AbstractInterpolationMethod end

"""
    AbstractInterpolationBoundaryMethod

Defines how to handle values outside of the data boundary.

Not all the `AbstractInterpolationMethod` support all the `AbstractInterpolationBoundaryMethod`s.
"""
abstract type AbstractInterpolationBoundaryMethod end

"""
    Throw

Throw an error when interpolating outside of range.
"""
struct Throw <: AbstractInterpolationBoundaryMethod end

"""
    Flat

When interpolating outside of range, use the boundary value.

For example, if the data is defined from t0 = 0 to t1 = 10, extrapolating at t=13 returns
the value at t1 = 10. When interpolating at t=-3, use t0 = 0.
"""
struct Flat <: AbstractInterpolationBoundaryMethod end

"""
    Linear

When interpolating outside of range, extend the line through the two closest points.

For example, if the data is defined at z = 0, 1, and 2, extrapolating at z = 3 continues
the line through the values at z = 1 and z = 2.
"""
struct Linear <: AbstractInterpolationBoundaryMethod end

"""
    Periodic

Repeat the data periodically along a spatial dimension.

The period is the span of the coordinates, so the first and last points are identified.
Longitudes that are equispaced and span 360 degrees when one spacing is added (e.g.,
`0.5:1:359.5`) are treated as the centers of cells: the period is 360 degrees, and values
between the last and the first points are interpolated across the seam.

`Periodic` is a spatial boundary condition, used by the `StencilRegridder`. For periodic
time, see `TimeVaryingInputs.PeriodicCalendar`.
"""
struct Periodic <: AbstractInterpolationBoundaryMethod end

"""
    extrapolation_bc(aim::AbstractInterpolationMethod)

Return the interpolation boundary conditions associated to `aim`.
"""
function extrapolation_bc(aim::AbstractInterpolationMethod)
    return aim.extrapolation_bc
end

"""
    NearestNeighbor(extrapolation_bc::AbstractInterpolationBoundaryMethod)

Return the value corresponding to the point closest to the input time (or position).

`extrapolation_bc` specifies how to deal with out of boundary values.
The default value is `Throw`.
"""
struct NearestNeighbor{BC <: AbstractInterpolationBoundaryMethod} <:
       AbstractInterpolationMethod
    extrapolation_bc::BC
end

function NearestNeighbor()
    return NearestNeighbor(Throw())
end

"""
    LinearInterpolation(extrapolation_bc::AbstractInterpolationBoundaryMethod)

Perform linear interpolation between the two neighboring points.

`extrapolation_bc` specifies how to deal with out of boundary values.
The default value is `Throw`.
"""
struct LinearInterpolation{BC <: AbstractInterpolationBoundaryMethod} <:
       AbstractInterpolationMethod
    extrapolation_bc::BC
end

function LinearInterpolation()
    return LinearInterpolation(Throw())
end

end
