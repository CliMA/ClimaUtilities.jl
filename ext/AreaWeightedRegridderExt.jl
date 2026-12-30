module AreaWeightedRegridderExt

import ClimaCore
import ClimaCore: DataLayouts, Fields, Geometry, Meshes, Quadratures, Spaces
import ClimaUtilities.Regridders

include("column_spaces.jl")

"""
    AreaWeightedRegridder{TARGET, WEIGHTS}

Store the destination and sampling policy between snapshots. `TARGET` and
`WEIGHTS` are the concrete types of the destination and optional weights.

# Fields
- `target`: Surface space or pair of global coordinate axes [degrees].
- `weights`: Valid area fractions on the source grid or `nothing` [-].
- `statistic`: Mean or population standard deviation.
- `fallback`: Sampling policy for insufficient coverage.
- `min_coverage`: Exclusive lower bound on valid area fraction [-].
"""
struct AreaWeightedRegridder{TARGET, WEIGHTS} <: Regridders.AbstractRegridder
    target::TARGET
    weights::WEIGHTS
    statistic::Symbol
    fallback::Symbol
    min_coverage::Float64
end

"""
    AreaWeightedRegridder(target; weights = nothing, statistic = :mean,
                          fallback = :error, min_coverage = 1e-12)

Compute local statistics of a global map over target node footprints.

Cubed-sphere nodes use spherical caps, with each source row clipped in
longitude at its center latitude. Rectilinear spaces use spherical box
overlap.

# Arguments
- `target`: A geographic surface or point space, or a pair of global
  `(longitude, latitude)` axes [degrees]. Latitude may ascend or descend.

# Keyword Arguments
- `weights`: Source area fractions in [0, 1] or a Boolean mask. By default,
  each valid source pixel contributes its full overlap area.
- `statistic`: Area-weighted `:mean` (default) or population `:std`.
- `fallback`: For insufficient coverage, `:error` (default) throws,
  `:nearest` selects the closest valid pixel in four-neighbor grid steps,
  and `:center` samples the enclosing pixel (zero if invalid).
- `min_coverage`: Minimum valid area fraction, exclusive. The default
  `1e-12` excludes slivers at coincident edges from coordinate roundoff.

# Returns
A regridder for local statistics. Node footprints can overlap, so this
operator does not conserve fluxes.

# Examples
```julia
import ClimaCore, ClimaUtilities.Regridders
source = ([-90.0, 90.0], [0.0])
regridder = Regridders.AreaWeightedRegridder(([0.0], [0.0]))
Regridders.regrid(regridder, reshape([1.0, 3.0], 2, 1), source)
```

See also [`ClimaUtilities.Regridders.regrid`](@ref).
"""
function Regridders.AreaWeightedRegridder(
    target::Union{Spaces.AbstractSpace, Tuple{AbstractVector, AbstractVector}};
    weights = nothing,
    statistic = :mean,
    fallback = :error,
    min_coverage = 1e-12,
)
    statistic in (:mean, :std) || throw(ArgumentError("Expected :mean or :std"))
    fallback in (:error, :nearest, :center) ||
        throw(ArgumentError("Expected :error, :nearest or :center"))
    0 <= min_coverage < 1 || throw(ArgumentError("Invalid minimum coverage"))
    return AreaWeightedRegridder(
        target,
        weights,
        statistic,
        fallback,
        Float64(min_coverage),
    )
end

# Longitude is periodic. Latitude may include the poles as half cells.
# The grid is stored south to north; `descending` records a reversed axis.
function global_grid(lon, lat)
    Base.require_one_based_indexing(lon, lat)
    nx, ny = length(lon), length(lat)
    nx > 0 && ny > 0 || throw(ArgumentError("Empty coordinate axis"))
    Δlon = 360.0 / nx
    all(x -> x isa Real && isfinite(x), lon) &&
    all(x -> x isa Real && isfinite(x), lat) ||
        throw(ArgumentError("Expected finite coordinates"))
    descending = first(lat) > last(lat)
    descending && (lat = reverse(lat))
    # Allow rounding of cell centers stored in single precision.
    tol = 2 * eps(Float32(360))
    polar = abs(first(lat) + 90) <= tol && abs(last(lat) - 90) <= tol
    Δlat = 180.0 / (ny - polar)
    west = Float64(first(lon)) - Δlon / 2
    # Recover a rounded origin on grids aligned with 0° or the dateline.
    for edge in (-180.0, 0.0)
        abs(west - edge) <= eps(Float32(first(lon))) && (west = edge)
    end
    south = polar ? -90.0 - Δlat / 2 : -90.0
    for (axis, edge, step) in ((lon, west, Δlon), (lat, south, Δlat))
        all(
            i -> abs(axis[i] - (edge + (i - 0.5) * step)) <= tol,
            eachindex(axis),
        ) && all(diff(axis) .> 0) || throw(
            ArgumentError(
                "Expected regular global axes with ascending longitude",
            ),
        )
    end
    sin_edges = [sind(clamp(south + j * Δlat, -90, 90)) for j in 0:ny]
    return (; nx, ny, west, south, Δlon, Δlat, sin_edges, descending)
end

# Multi-source breadth-first search. Store donor indices, not filled data:
# filling the input before averaging would give masked pixels finite weight.
function nearest_valid_indices(valid)
    nx, ny = size(valid)
    donor = zeros(Int, nx, ny)
    queue = Vector{Int}(undef, length(valid))
    tail = 0
    for k in eachindex(valid)
        valid[k] || continue
        donor[k] = k
        tail += 1
        queue[tail] = k
    end
    iszero(tail) && throw(ArgumentError("No valid source pixels"))
    head = 1
    while head <= tail
        k = queue[head]
        head += 1
        i = mod1(k, nx)
        for n in (
            i == 1 ? k + nx - 1 : k - 1,
            i == nx ? k - nx + 1 : k + 1,
            k - nx,
            k + nx,
        )
            if 1 <= n <= length(donor) && donor[n] == 0
                donor[n] = donor[k]
                tail += 1
                queue[tail] = n
            end
        end
    end
    return donor
end

function source_data(regridder, data, dimensions)
    length(dimensions) == 2 || throw(DimensionMismatch("Expected two axes"))
    grid = global_grid(dimensions...)
    inputs = data isa NamedTuple ? data : (; values = data)
    haskey(inputs, :values) &&
    issubset(keys(inputs), (:values, :weights, :variances)) ||
        throw(ArgumentError("Expected values and optional weights, variances"))
    values = inputs.values
    weights = get(inputs, :weights, nothing)
    !isnothing(weights) &&
        !isnothing(regridder.weights) &&
        throw(ArgumentError("Supply weights only once"))
    weights = isnothing(weights) ? regridder.weights : weights
    variances = get(inputs, :variances, nothing)
    for a in (values, weights, variances)
        isnothing(a) && continue
        Base.require_one_based_indexing(a)
        size(a) == (grid.nx, grid.ny) ||
            throw(DimensionMismatch("Expected a (longitude, latitude) map"))
    end
    if grid.descending
        values, weights, variances = map((values, weights, variances)) do a
            isnothing(a) ? a : reverse(a; dims = 2)
        end
    end
    valid = falses(size(values))
    for k in eachindex(valid)
        w = isnothing(weights) ? 1.0 : weights[k]
        (ismissing(w) || !isfinite(w) || iszero(w)) && continue
        0 < w <= 1 || throw(ArgumentError("Area fraction outside [0, 1]"))
        v =
            isnothing(variances) || regridder.statistic == :mean ? 0.0 :
            variances[k]
        (ismissing(v) || !isfinite(v)) && continue
        v >= 0 || throw(ArgumentError("Negative within-cell variance"))
        valid[k] = !ismissing(values[k]) && isfinite(values[k])
    end
    # The donor map is built once, on the first empty footprint.
    donors = Ref{Matrix{Int}}()
    return (; grid, values, weights, variances, valid, donors)
end

struct BoxFootprint
    half_lon::Float64
    half_lat::Float64
end
struct CapFootprint
    radius::Float64
end

function footprint(space::Spaces.SpectralElementSpace2D)
    mesh = Spaces.topology(space).mesh
    if mesh isa Meshes.AbstractCubedSphere
        # A cap of angular radius r has area 4π R² sin²(r / 2).
        dx = Float64(Spaces.node_horizontal_length_scale(space))
        return CapFootprint(2 * asind(dx / (2 * sqrt(π) * mesh.domain.radius)))
    elseif mesh isa Meshes.RectilinearMesh
        n = Quadratures.unique_degrees_of_freedom(
            Spaces.quadrature_style(space),
        )
        function half_spacing(interval)
            (; coord_min, coord_max) = interval.domain
            span = Geometry.component(coord_max - coord_min, 1)
            return abs(Float64(span)) / (2 * n * Meshes.nelements(interval))
        end
        a, b = mesh.intervalmesh1, mesh.intervalmesh2
        lon, lat = a.domain.coord_min isa Geometry.LatPoint ? (b, a) : (a, b)
        return BoxFootprint(half_spacing(lon), half_spacing(lat))
    end
    throw(ArgumentError("Unsupported surface mesh"))
end
footprint(::Union{Spaces.PointSpace, MultiPointSpace}) = BoxFootprint(0, 0)
footprint(::Spaces.AbstractSpace) =
    throw(ArgumentError("Expected a surface or point space"))

function pixel_statistic(regridder, source, x, y)
    (; nx, ny) = source.grid
    i = mod1(floor(Int, x) + 1, nx)
    j = clamp(floor(Int, y) + 1, 1, ny)
    k = i + (j - 1) * nx
    if !source.valid[i, j]
        regridder.fallback == :center && return 0.0
        regridder.fallback == :error &&
            throw(ArgumentError("No valid source pixel"))
        if !isassigned(source.donors)
            source.donors[] = nearest_valid_indices(source.valid)
        end
        k = source.donors[][i, j]
    end
    regridder.statistic == :mean && return Float64(source.values[k])
    return isnothing(source.variances) ? 0.0 :
           sqrt(Float64(source.variances[k]))
end

# Half-width on the latitude circle through a source row. At a pole the
# whole circle is included or excluded by the latitude test. Roundoff can
# place a polar row past ±90°, where its cosine is negative.
function row_half_width(cap::CapFootprint, lat, row_lat)
    abs(lat - row_lat) > cap.radius && return -1.0
    den = cosd(lat) * cosd(row_lat)
    den <= 0 && return 180.0
    # Haversines retain accuracy for caps much smaller than one degree.
    arg = (sind(cap.radius / 2)^2 - sind((lat - row_lat) / 2)^2) / den
    return 2 * asind(sqrt(clamp(arg, 0, 1)))
end

# Integrate by latitude row. The common longitude spacing and radius
# cancel in normalized weights, leaving Δsin(latitude) times the width
# in source pixels. The result is a population statistic, not a sample
# estimate with a degrees-of-freedom correction.
function footprint_statistic(regridder, source, region, lon, lat)
    (; nx, ny, west, south, Δlon, Δlat, sin_edges) = source.grid
    x = (lon - west) / Δlon
    y = (lat - south) / Δlat
    h = region isa BoxFootprint ? region.half_lat : region.radius
    if iszero(h) || (region isa BoxFootprint && iszero(region.half_lon))
        return pixel_statistic(regridder, source, x, y)
    end
    j0 = max(1, floor(Int, y - h / Δlat) + 1)
    j1 = min(ny, ceil(Int, y + h / Δlat))
    lo = sind(clamp(lat - h, -90, 90))
    hi = sind(clamp(lat + h, -90, 90))
    area = weight = μ = weighted_variance_sum = 0.0
    for j in j0:j1
        if region isa BoxFootprint
            width = min(region.half_lon, 180.0)
            dy = min(hi, sin_edges[j + 1]) - max(lo, sin_edges[j])
        else
            width = row_half_width(region, lat, south + (j - 0.5) * Δlat)
            width < 0 && continue
            dy = sin_edges[j + 1] - sin_edges[j]
        end
        dy > 0 || continue
        # In unwrapped cell units, tile m spans [m, m+1]. At a seam a
        # box may cover disjoint parts of the same source cell.
        left, right = x - width / Δlon, x + width / Δlon
        start, stop = if width >= 180
            (0, nx - 1)
        else
            (floor(Int, left), ceil(Int, right) - 1)
        end
        for m in start:stop
            i = mod1(m + 1, nx)
            dx = width >= 180 ? 1.0 : min(right, m + 1) - max(left, m)
            a = dy * dx
            area += a
            source.valid[i, j] || continue
            w =
                isnothing(source.weights) ? a :
                a * Float64(source.weights[i, j])
            w > 0 || continue
            # Merge weighted central moments. Summing raw second moments
            # loses small variances on large backgrounds.
            total = weight + w
            δ = Float64(source.values[i, j]) - μ
            ratio = w / total
            μ += ratio * δ
            if regridder.statistic == :std
                v =
                    isnothing(source.variances) ? 0.0 :
                    Float64(source.variances[i, j])
                weighted_variance_sum += w * v + (ratio * weight) * δ^2
            end
            weight = total
        end
    end
    if weight > regridder.min_coverage * area
        return regridder.statistic == :mean ? μ :
               sqrt(weighted_variance_sum / weight)
    end
    if regridder.fallback == :error &&
       !(region isa CapFootprint && iszero(area))
        throw(ArgumentError("Insufficient valid area"))
    end
    # Empty-footprint ties go east and north. The 0.001-pixel band
    # covers Float32 coordinate error on 5′ grids. Point samples use
    # the enclosing pixel directly.
    offset = regridder.fallback == :nearest ? 0.001 : 0.0
    return pixel_statistic(regridder, source, x + offset, y + offset)
end

"""
    regrid(regridder::AreaWeightedRegridder, data, dimensions)

Combine cell means and optional within-cell variances by overlap area.

# Arguments
- `regridder`: An [`ClimaUtilities.Regridders.AreaWeightedRegridder`](@ref)
  instance.
- `data`: A host matrix of cell means or a named tuple with `values` and
  optional `weights` and `variances` of the same size. Supply weights here
  or in the constructor, not both. Missing and nonfinite samples are
  excluded. For `:std`, the total variance is the variance of cell means
  plus the mean of within-cell variances (zero when omitted).
- `dimensions`: Regular `(longitude, latitude)` axes [degrees], in the
  order of `data`. Longitude ascends and wraps once with no duplicate
  endpoint. Latitude ascends or descends and may include both poles as
  half cells.

# Returns
A field in the target precision on the target device, or a host `Float64`
matrix for axis targets, in the units of `values`. Inactive nodes are zero.
Points and caps that miss all sample locations use the enclosing pixel
when valid. An invalid map shape raises `DimensionMismatch`.

# Examples
```julia
import ClimaCore, ClimaUtilities.Regridders
source = ([-90.0, 90.0], [0.0])
values = reshape([1.0, 3.0], 2, 1)
variances = fill(3.0, 2, 1)
reg = Regridders.AreaWeightedRegridder(([0.0], [0.0]); statistic = :std)
Regridders.regrid(reg, (; values, variances), source) # standard deviation 2
```
"""
function Regridders.regrid(regridder::AreaWeightedRegridder, data, dimensions)
    source = source_data(regridder, data, dimensions)
    target = regridder.target
    if target isa Tuple
        grid = global_grid(target...)
        box = BoxFootprint(grid.Δlon / 2, grid.Δlat / 2)
        return Float64[
            footprint_statistic(
                regridder,
                source,
                box,
                Float64(lon),
                Float64(lat),
            ) for lon in target[1], lat in target[2]
        ]
    end
    coords = Fields.coordinate_field(target)
    eltype(coords) <: Union{Geometry.LatLongPoint, Geometry.LatLongZPoint} ||
        throw(ArgumentError("Expected geographic coordinates"))
    region = footprint(target)
    result = Fields.zeros(target)
    FT = eltype(result)
    mask = Spaces.get_mask(target)
    active =
        mask isa DataLayouts.NoMask ? nothing : Array(parent(mask.is_active))
    lons, lats = Array(parent(coords.long)), Array(parent(coords.lat))
    host = zeros(FT, size(lons))
    for k in eachindex(host)
        isnothing(active) || active[k] || continue
        host[k] = footprint_statistic(
            regridder,
            source,
            region,
            Float64(lons[k]),
            Float64(lats[k]),
        )
    end
    copyto!(parent(result), host)
    return result
end

end
