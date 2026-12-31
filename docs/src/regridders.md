# [`Regridders`](@id regridder_module)

Simulations often need to import external data directly onto the computational
grid. The `Regridders` module implements different schemes to accomplish this
goal.

`Regridders` provides three schemes:

1. `TempestRegridder` uses
   [TempestRemap](https://github.com/ClimateGlobalChange/tempestremap) (through
   `ClimaCoreTempestRemap`) to perform conservative interpolation onto lat-long
   grids. `TempestRegridder` only works for single-threaded CPU runs and works
   directly with files.
2. `InterpolationsRegridder` uses
   [Interpolations.jl](https://github.com/JuliaMath/Interpolations.jl) to
   perform non-conservative linear interpolation onto lat-long(-z) and x-y-z grids.
   `InterpolationsRegridder` works directly with data.
3. `AreaWeightedRegridder` computes local means or standard deviations from
   valid source pixels, including masks and fractional coverage.

!!! note

    While the `Regridders` can be used independently, most users will find their
    needs are immediately met by the [`SpaceVaryingInputs` and
    `TimeVaryingInputs`](@ref) interfaces. These higher-level objects implement
    everything that is needed to read a file to the model grid (internally using the
    `Regridders`).

If a regridder type is not specified by the user, and multiple are available,
the `InterpolationsRegridder` will be used by default. At least one regridder
extension must be loaded to be able to use regridding.

## Area-weighted statistics

Use `:AreaWeightedRegridder` explicitly to summarize a map over the area
represented by a node. Loading `ClimaCore` enables the regridder. For
example, to exclude water pixels and fill empty footprints from nearby land:

```julia
import ClimaCore, NCDatasets
using ClimaUtilities.SpaceVaryingInputs: SpaceVaryingInput

height = SpaceVaryingInput(
    path, "height", space;
    regridder_type = :AreaWeightedRegridder,
    regridder_kwargs = (; weights = land_mask, fallback = :nearest),
)
```

`land_mask` is a Boolean matrix on the **source** grid. The target space's
mask does not identify invalid source pixels. Inactive target nodes are
skipped and set to zero. If valid area fractions and within-pixel
variances are in the same file, pass them in source order:

```julia
spread = SpaceVaryingInput(
    path, ["mean", "variance", "fraction"], space;
    regridder_type = :AreaWeightedRegridder,
    regridder_kwargs = (; statistic = :std, fallback = :center),
    compose_function = (values, variances, weights) ->
        (; values, variances, weights),
)
```

The variance combines the mean of the within-pixel variances with the
variance of the pixel means. Both use overlap area times valid fraction.
Omit `variances` to compute the spread of the pixel means alone. The
`:mean` statistic ignores within-pixel variances. Missing and nonfinite
samples in the inputs to the chosen statistic receive zero weight. Empty
footprints raise an error by default. `:center` returns the enclosing
pixel's statistic (zero for an invalid pixel); `:nearest` uses the
closest valid pixel in horizontal and vertical grid steps from the
enclosing pixel, wrapping in longitude. For empty footprints, centers
within 0.001 pixel of an edge select the pixel to the east or north to
stabilize ties across coordinate precisions. Column-major order breaks
ties between equally distant donors. `min_coverage` rejects footprints at or
below a specified valid fraction (default `1e-12` to ignore roundoff-sized
slivers near a mask boundary). If a cap is small enough to miss every row
center, the enclosing pixel supplies the value when valid.

Source matrices have regularly spaced global longitude and latitude axes in
degrees. Longitude is ascending and periodic with no duplicate endpoint.
Latitude may be ascending or descending, and its centers may include both
poles as half cells. Weights and variances use the same axis order. For a
mask on a different grid, regrid it to the data axes first:

```julia
import ClimaCore, ClimaUtilities.Regridders
regridder = Regridders.AreaWeightedRegridder((data_lon, data_lat))
fraction = Regridders.regrid(regridder, mask, (mask_lon, mask_lat))
```

Regular grids and rectilinear spaces use spherical box overlap at the mean
node spacing. Cubed-sphere caps have the mean nodal area. Each row is
sampled at its center latitude and weighted by its longitude overlap with
the cap. A point samples the enclosing pixel. These local footprints can
overlap; use Tempest for conservative remapping. Each rank processes the
source on the CPU in `Float64` and copies the result to the target device
and precision.

## [`TempestRegridder`](@id tempest_regridder)

> This extension is loaded when loading `ClimaCoreTempestRemap`

`TempestRegridder` performs conservative interpolation of lat-lon grids onto
computational domains. `TempestRegridder` performs all the interpolation ahead
of time and saves the regridded fields to HDF5 files that can be read during the
simulation.

Currently, `TempestRegridder` does not support regridding on 3D domains.
The `InterpolationsRegridder` described below can be used for these cases.

### Example

Assuming `target_space` is a `ClimaCore` 2D spherical field, the input data is
the variable `u` in the file `era5_example.nc`, and we want to read the data
associated with date `target_date`.

```julia
import ClimaUtilities.Regridders
import ClimaCoreTempestRemap
# Loading ClimaCoreTempest automatically loads TempestRegridder

reg = Regridders.TempestRegridder(target_space, "regrid_output", "u", "era5_example.nc")
# When reg is created, the variable `u` is regridded and the output files
# are saved to the `regrid_output` folder

regridded_u = Regridders.regrid(reg, target_date)
```

## [`InterpolationsRegridder`](@id interp_regridder)

> This extension is loaded when loading `ClimaCore` and `Interpolations`

By default, `InterpolationsRegridder` performs linear interpolation of input data (linear
along each direction) and returns a `ClimaCore` `Field` defined on the
`target_space`.

Nearest neighbor spatial interpolation is also supported, and is
chosen by passing `interpolation_method = Interpolations.Constant()`
to the `InterpolationsRegridder` constructor. This feature is available
in versions of ClimaUtilities after v0.1.24.

Currently, `InterpolationsRegridder` only supports spherical shells and extruded
spherical shells (but it could be easily extended to other domains).

`InterpolationsRegridder` are created once, they are tied to a `target_space`,
but can be used with any input data. With MPI runs, every process computes the
interpolating function. This is always done on the CPU and moved to GPU for
accelerated runs.

By default, `InterpolationsRegridder` assumes you are interpolating on a globe
and the default extrapolation boundary conditions are: periodic (along
longitudes), copy (along latitude), and throwing an error (along z). These can
be changed by passing the `extrapolation_bc` to the constructor of the regridder.

## FAQ: How do I enable linear extrapolation in z?

Create the regridder like this:
```julia
import Interpolations as Intp

extrapolation_bc = (Intp.Periodic(), Intp.Flat(), Intp.Linear())
regridder = InterpolationsRegridder(target_space; extrapolation_bc)
```

### Example

Assuming `target_space` is a `ClimaCore` 2D spherical field.
```julia
import ClimaUtilities.Regridders
import ClimaCore, Interpolations
# Loading ClimaCore and Interpolations automatically loads InterpolationsRegridder

reg = Regridders.InterpolationsRegridder(target_space)

# Now we can regrid any data
lon = collect(-180:1:180)
lat = collect(-90:1:90)
# It has to be lon, lat (because this is the assumed order in the CF conventions)
dimensions = (lon, lat)

data = rand((length(lon), length(lat)))

interpolated_data = Regridders.regrid(reg, data, dimensions)
interpolated_2data = Regridders.regrid(reg, 2 .* data, dimensions)
```

## API

```@docs
ClimaUtilities.Regridders.TempestRegridder
ClimaUtilities.Regridders.AreaWeightedRegridder
ClimaUtilities.Regridders.InterpolationsRegridder
ClimaUtilities.Regridders.regrid
```
