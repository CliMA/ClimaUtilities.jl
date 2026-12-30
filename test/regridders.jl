using Test

import ClimaUtilities
import ClimaUtilities: Regridders, DataHandling
import NCDatasets
import ClimaCore
import ClimaComms
@static pkgversion(ClimaComms) >= v"0.6" && ClimaComms.@import_required_backends

const context = ClimaComms.context()
ClimaComms.init(context)

include("TestTools.jl")

@testset "default_regridder_type" begin
    # Case 1: no regridder available
    @test_throws ErrorException Regridders.default_regridder_type()

    # Case 2: only TempestRegridder available
    import ClimaCoreTempestRemap
    @test Regridders.default_regridder_type() == :TempestRegridder

    # Case 3: TempestRegridder and InterpolationsRegridder both available
    import Interpolations
    @test Regridders.default_regridder_type() == :InterpolationsRegridder

    # Case 4: only TempestRegridder available
    # This case is not currently tested because we don't have a way to remove
    #  previously-loaded extensions.
end

@testset "InterpolationsRegridder incorrect dimensions" begin
    lon, lat, z =
        collect(-180.0:1:180.0), collect(-90.0:1:90), collect(0.0:1.0:100.0)
    dimensions3D = (lon, lat, z)
    dimensions3D_reversed = (lon, reverse(lat), reverse(z))
    dimensions2D = (lon, lat)
    dimensions2D_reversed = (lon, reverse(lat))
    size3D = (361, 181, 101)
    size2D = (361, 181)
    data_lat2D = zeros(size2D)
    data_lat2D_reversed = zeros(size2D)
    data_lon2D = zeros(size2D)
    data_lat3D = zeros(size3D)
    data_lat3D_reversed = zeros(size3D)
    data_lon3D = zeros(size3D)
    data_z3D = zeros(size3D)
    data_z3D_reversed = zeros(size3D)
    for i in 1:length(lon)
        data_lat2D[i, :] .= lat
        data_lat2D_reversed[i, :] .= reverse(lat)
    end
    for i in 1:length(lat)
        data_lon2D[:, i] .= lon
    end
    for i in 1:length(lon)
        data_lat3D_reversed[i, :, :] .= reverse(lat)
        data_lat3D[i, :, :] .= lat
    end
    for i in 1:length(lat)
        data_lon3D[:, i, :] .= lon
    end
    for i in 1:length(lon)
        for j in 1:length(lat)
            data_z3D_reversed[i, j, :] .= reverse(z)
            data_z3D[i, j, :] .= z
        end
    end
    spaces = make_spherical_space(Float64; context)
    horzspace = spaces.horizontal
    hv_center_space = spaces.hybrid


    # 3D space
    extrapolation_bc = (
        Interpolations.Periodic(),
        Interpolations.Flat(),
        Interpolations.Flat(),
    )
    # create one regridder with no transformations to dimensions needed
    # create another regridder that reverses the second dimension
    reg_horz = Regridders.InterpolationsRegridder(horzspace)
    reg_horz_reversed = Regridders.InterpolationsRegridder(
        horzspace;
        dim_increasing = (true, false),
    )
    # check that `reg_horz_reversed` reverses lon and not lat as expected
    regridded_lat = Regridders.regrid(reg_horz, data_lat2D, dimensions2D)
    regridded_lon = Regridders.regrid(reg_horz, data_lon2D, dimensions2D)
    regridded_lat_reversed = Regridders.regrid(
        reg_horz_reversed,
        data_lat2D_reversed,
        dimensions2D_reversed,
    )
    regridded_lon_reversed =
        Regridders.regrid(reg_horz_reversed, data_lon2D, dimensions2D_reversed)
    @test regridded_lat_reversed == regridded_lat
    @test regridded_lon_reversed == regridded_lon

    # Create one regridder with no transformations to dimensions needed
    # Create another regridder that reverses the second and third dimensions
    reg_hv =
        Regridders.InterpolationsRegridder(hv_center_space; extrapolation_bc)
    regridded_lat = Regridders.regrid(reg_hv, data_lat3D, dimensions3D)
    regridded_lon = Regridders.regrid(reg_hv, data_lon3D, dimensions3D)
    regridded_z = Regridders.regrid(reg_hv, data_z3D, dimensions3D)
    dim_increasing = (true, false, false)
    reg_hv_reversed = Regridders.InterpolationsRegridder(
        hv_center_space;
        extrapolation_bc,
        dim_increasing,
    )
    regridded_lat_reversed = Regridders.regrid(
        reg_hv_reversed,
        data_lat3D_reversed,
        dimensions3D_reversed,
    )
    regridded_lon_reversed =
        Regridders.regrid(reg_hv_reversed, data_lon3D, dimensions3D_reversed)
    regridded_z_reversed = Regridders.regrid(
        reg_hv_reversed,
        data_z3D_reversed,
        dimensions3D_reversed,
    )
    @test regridded_lat_reversed == regridded_lat
    @test regridded_lon_reversed == regridded_lon
    @test regridded_z_reversed == regridded_z

    @test_throws "Dimensions must be monotonically increasing to use regrid!. Sort the dimensions first, or use regrid." Regridders.regrid!(
        zeros(axes(regridded_z_reversed)),
        reg_hv_reversed,
        data_lat3D,
        dimensions3D_reversed,
    )
end

@testset "InterpolationsRegridder" begin

    lon, lat, z =
        collect(-180.0:1:180.0), collect(-90.0:1:90), collect(0.0:1.0:100.0)
    dimensions2D = (lon, lat)
    dimensions3D = (lon, lat, z)
    size2D = (361, 181)
    size3D = (361, 181, 101)
    data_lat2D = zeros(size2D)
    data_lon2D = zeros(size2D)
    for i in 1:length(lon)
        data_lat2D[i, :] .= lat
    end
    for i in 1:length(lat)
        data_lon2D[:, i] .= lon
    end

    periodic_lon = collect(-179.5:1:179.5)
    periodic_dimensions2D = (periodic_lon, lat)
    periodic_size2D = (360, 181)
    periodic_data_lon2D = zeros(periodic_size2D)
    for i in 1:length(lat)
        periodic_data_lon2D[:, i] .= periodic_lon
    end

    data_lat3D = zeros(size3D)
    data_lon3D = zeros(size3D)
    data_z3D = zeros(size3D)
    for i in 1:length(lon)
        data_lat3D[i, :, :] .= lat
    end
    for i in 1:length(lat)
        data_lon3D[:, i, :] .= lon
    end
    for i in 1:length(lon)
        for j in 1:length(lat)
            data_z3D[i, j, :] .= z
        end
    end

    for FT in (Float32, Float64)
        spaces = make_spherical_space(FT; context)
        horzspace = spaces.horizontal
        hv_center_space = spaces.hybrid

        reg_horz = Regridders.InterpolationsRegridder(horzspace)

        periodic_reg_horz = Regridders.InterpolationsRegridder(horzspace)

        regridded_lat = Regridders.regrid(reg_horz, data_lat2D, dimensions2D)
        regridded_lon = Regridders.regrid(reg_horz, data_lon2D, dimensions2D)
        regridded_periodic_lon = Regridders.regrid(
            periodic_reg_horz,
            periodic_data_lon2D,
            periodic_dimensions2D,
        )

        # now repeat the regrid with in place method, and check that the result is the same
        in_place_regridded_lat = zeros(axes(regridded_lat))
        in_place_regridded_lon = zeros(axes(regridded_lon))
        in_place_regridded_periodic_lon = zeros(axes(regridded_periodic_lon))
        Regridders.regrid!(
            in_place_regridded_lat,
            reg_horz,
            FT.(data_lat2D),
            map(x -> FT.(x), dimensions2D),
        )
        Regridders.regrid!(
            in_place_regridded_lon,
            reg_horz,
            FT.(data_lon2D),
            map(x -> FT.(x), dimensions2D),
        )
        Regridders.regrid!(
            in_place_regridded_periodic_lon,
            periodic_reg_horz,
            FT.(periodic_data_lon2D),
            map(x -> FT.(x), periodic_dimensions2D),
        )


        @test regridded_lat == in_place_regridded_lat
        @test regridded_lon == in_place_regridded_lon
        @test regridded_periodic_lon == in_place_regridded_periodic_lon

        coordinates = ClimaCore.Fields.coordinate_field(horzspace)

        # Since lon uses periodic BCs but is not periodic itself, error is large at 180 degrees.
        # We check that the error is small at other indices, and that the values at -180 and 180 agree.
        function check_lon_error(coords_lon, lon_regrid)
            inds_normal = findall(!=(180), Array(parent(coords_lon)))
            err_lon = abs.(
                Array(parent(coords_lon))[inds_normal] .-
                Array(parent(lon_regrid))[inds_normal],
            )
            @test maximum(err_lon) < 1e-4

            inds_lon_180 = findall(==(180), Array(parent(coords_lon)))
            inds_lon_neg180 = findall(==(-180), Array(parent(coords_lon)))
            err_lon_180 = abs.(
                Array(parent(lon_regrid))[inds_lon_180] .-
                Array(parent(coords_lon))[inds_lon_neg180],
            )
            @test maximum(err_lon_180) < 1e-5
        end

        # Compute max err
        err_lat = abs.(coordinates.lat .- regridded_lat)
        @test maximum(err_lat) < 1e-5
        check_lon_error(coordinates.long, regridded_lon)

        # Check periodic oncell boundary conditions
        # Because of how the data is specified, the errors will be large at
        # 180.0 degrees and -180.0 degrees along the longitudes
        diff_coordinates =
            parent(coordinates.long) - parent(regridded_periodic_lon)
        inds_not_ends = findall(
            x -> !(x ≈ 180.0 || x ≈ -180.0),
            Array(parent(coordinates.long)),
        )
        @test minimum(abs.(view(diff_coordinates, inds_not_ends))) ≈ 0.0

        # When lon is 180.0 or -180.0, then coordinates.lon is 180.0 or -180.0
        # respectively. Since periodic_lon is collect(-179.5:1:179.5) with
        # periodic oncell boundary condition, when the input to the
        # interpolation along the longitude dimension is 180.0 or -180.0, it
        # should be 0.0 for both cases. Hence, we get the results below.
        # This happens when lon = 180.0
        inds_180_end = findall(x -> x ≈ 180.0, Array(parent(coordinates.long)))
        @test all(≈(180.0), view(diff_coordinates, inds_180_end))

        # This happens when lon = -180.0
        inds_neg_180_end =
            findall(x -> x ≈ -180.0, Array(parent(coordinates.long)))
        @test all(≈(-180.0), view(diff_coordinates, inds_neg_180_end))

        # 3D space
        extrapolation_bc = (
            Interpolations.Periodic(),
            Interpolations.Flat(),
            Interpolations.Flat(),
        )

        reg_hv = Regridders.InterpolationsRegridder(
            hv_center_space;
            extrapolation_bc,
        )

        regridded_lat = Regridders.regrid(reg_hv, data_lat3D, dimensions3D)
        regridded_lon = Regridders.regrid(reg_hv, data_lon3D, dimensions3D)
        regridded_z = Regridders.regrid(reg_hv, data_z3D, dimensions3D)

        in_place_regridded_lat = zeros(axes(regridded_lat))
        in_place_regridded_lon = zeros(axes(regridded_lon))
        in_place_regridded_z = zeros(axes(regridded_z))
        Regridders.regrid!(
            in_place_regridded_lat,
            reg_hv,
            FT.(data_lat3D),
            map(x -> FT.(x), dimensions3D),
        )
        Regridders.regrid!(
            in_place_regridded_lon,
            reg_hv,
            FT.(data_lon3D),
            map(x -> FT.(x), dimensions3D),
        )
        Regridders.regrid!(
            in_place_regridded_z,
            reg_hv,
            FT.(data_z3D),
            map(x -> FT.(x), dimensions3D),
        )

        @test regridded_lat == in_place_regridded_lat
        @test regridded_lon == in_place_regridded_lon
        @test regridded_z == in_place_regridded_z

        coordinates = ClimaCore.Fields.coordinate_field(hv_center_space)

        # Compute max err
        err_lat = abs.(coordinates.lat .- regridded_lat)
        err_z = abs.(coordinates.z .- regridded_z)

        @test maximum(err_lat) < 1e-5
        @test maximum(err_z) < 1e-5
        check_lon_error(coordinates.long, regridded_lon)

        # 2D space with LatLongZ coordinates
        surface_space = ClimaCore.Spaces.level(hv_center_space, 1) # SpectralElementSpace2D with LatLongZPoint coordinates
        coordinates = ClimaCore.Fields.coordinate_field(surface_space)
        @assert !(
            surface_space isa ClimaCore.Spaces.ExtrudedFiniteDifferenceSpace
        )
        @assert eltype(coordinates) <: ClimaCore.Geometry.LatLongZPoint

        # 3D data
        reg_2d = Regridders.InterpolationsRegridder(surface_space)

        regridded_lat_3d = Regridders.regrid(reg_2d, data_lat3D, dimensions3D)
        regridded_lon_3d = Regridders.regrid(reg_2d, data_lon3D, dimensions3D)

        # Compute max err
        err_lat = abs.(coordinates.lat .- regridded_lat_3d)
        @test maximum(err_lat) < 1e-5
        check_lon_error(coordinates.long, regridded_lon_3d)

        # 2D data
        regridded_lat_2d = Regridders.regrid(reg_2d, data_lat2D, dimensions2D)
        regridded_lon_2d = Regridders.regrid(reg_2d, data_lon2D, dimensions2D)

        err_lat = abs.(coordinates.lat .- regridded_lat_2d)
        @test maximum(err_lat) < 1e-5
        check_lon_error(coordinates.long, regridded_lon_2d)
    end
end

@testset "Interpolation method" begin
    # Test constant interpolation method
    lon, lat, z =
        collect(0.0:1:360), collect(-90.0:1:90), collect(0.0:1.0:100.0)
    dimensions2D = (lon, lat)
    dimensions3D = (lon, lat, z)
    size2D = (361, 181)
    size3D = (361, 181, 101)
    ones_2Ddata = ones(size2D)
    ones_3Ddata = ones(size3D)

    for FT in (Float32, Float64)
        spaces = make_spherical_space(FT; context)
        horzspace = spaces.horizontal
        hv_center_space = spaces.hybrid

        reg_horz = Regridders.InterpolationsRegridder(
            horzspace,
            interpolation_method = Interpolations.Constant(),
        )
        reg_hv = Regridders.InterpolationsRegridder(
            hv_center_space,
            interpolation_method = Interpolations.Constant(),
        )

        regridded_2Ddata =
            Regridders.regrid(reg_horz, ones_2Ddata, dimensions2D)
        regridded_3Ddata = Regridders.regrid(reg_hv, ones_3Ddata, dimensions3D)

        @test all(x -> x == one(x), parent(regridded_2Ddata))
        @test all(x -> x == one(x), parent(regridded_3Ddata))
    end

    @testset "InterpolationsRegridder dim_names and validation" begin
        lon, lat, z =
            collect(-180.0:1:180.0), collect(-90.0:1:90), collect(0.0:1:100.0)
        dimensions_correctly_ordered = (lon, lat, z)
        dimensions_wrongly_ordered = (reverse(lon), lat, z)  # lon decreasing, others increasing
        size3D = (361, 181, 101)
        data_3D = zeros(size3D)

        for FT in (Float32, Float64)
            spaces = make_spherical_space(FT; context)
            hv_center_space = spaces.hybrid

            # Test that properly ordered dim_names and dim_increasing work together
            dim_names_correct = ("lon", "lat", "z")
            dim_increasing_correct = (true, true, true)

            reg_correct = Regridders.InterpolationsRegridder(
                hv_center_space;
                dim_names = dim_names_correct,
                dim_increasing = dim_increasing_correct,
            )

            result = Regridders.regrid(
                reg_correct,
                data_3D,
                dimensions_correctly_ordered,
            )
            @test isa(result, ClimaCore.Fields.Field)

            # Test that wrongly ordered dimensions work with proper
            # dim_increasing setting When dimensions are not monotonically
            # increasing, we can still get correct interpolation by setting
            # dim_increasing properly. The regridder will internally reverse the
            # decreasing dimension and corresponding data slices, so the final
            # result should be identical to using correctly ordered dimensions.
            dim_increasing_wrong = (false, true, true)  # lon decreasing, lat/z increasing
            reg_wrong = Regridders.InterpolationsRegridder(
                hv_center_space;
                dim_names = dim_names_correct,
                dim_increasing = dim_increasing_wrong,
            )

            result_wrong = Regridders.regrid(
                reg_wrong,
                data_3D,
                dimensions_wrongly_ordered,
            )
            @test isa(result_wrong, ClimaCore.Fields.Field)
            # Results should be equivalent since we're handling dimension order
            @test result_wrong == result

            # Test Z-space with 3D input data and dim_names
            z_space = make_z_only_space(FT; context)
            reg_z_with_names = Regridders.InterpolationsRegridder(
                z_space;
                dim_names = ("lon", "lat", "z"),
            )

            # Should work with proper dim_names to identify z dimension
            result_z = Regridders.regrid(
                reg_z_with_names,
                data_3D,
                dimensions_correctly_ordered,
            )
            @test isa(result_z, ClimaCore.Fields.Field)

            # Test Z-space WITHOUT dim_names 
            reg_z_no_names = Regridders.InterpolationsRegridder(z_space)

            # This should issue a warning about missing dim_names
            @test_logs (
                :warn,
                r"dim_names not provided.*Assuming dimensions are ordered.*lon.*lat.*z",
            ) begin
                Regridders.regrid(
                    reg_z_no_names,
                    data_3D,
                    dimensions_correctly_ordered,
                )
            end
            # Test that regridder creation accepts dim_names parameter
            reg_with_names_and_increasing = Regridders.InterpolationsRegridder(
                hv_center_space;
                dim_names = ("lon", "lat", "z"),
                dim_increasing = (true, true, true),
            )
            @test reg_with_names_and_increasing.dim_names ===
                  ("lon", "lat", "z")
            @test reg_with_names_and_increasing.dim_increasing ===
                  (true, true, true)
        end
    end

    @testset "Z-only space functionality" begin
        lon, lat, z =
            collect(-180.0:1:180.0), collect(-90.0:1:90), collect(0.0:1:100.0)
        dimensions3D = (lon, lat, z)
        size3D = (361, 181, 101)
        data_3D = zeros(size3D)

        for FT in (Float32, Float64)
            z_space = make_z_only_space(FT; context)

            # Test Z-space regridder creation
            reg_z = Regridders.InterpolationsRegridder(z_space)
            @test reg_z.target_space === z_space
            @test reg_z.dim_names === nothing
            @test reg_z.dim_increasing === (true,)

            # Test regridding with dim_names to identify vertical dimension
            reg_z_with_names = Regridders.InterpolationsRegridder(
                z_space;
                dim_names = ("lon", "lat", "z"),
            )

            result = Regridders.regrid(reg_z_with_names, data_3D, dimensions3D)
            @test isa(result, ClimaCore.Fields.Field)

            # Test with different dimension orders in dim_names
            # Should work regardless of horizontal dimension order
            for dim_names_test in [("lat", "lon", "z"), ("lon", "lat", "z")]
                reg_test = Regridders.InterpolationsRegridder(
                    z_space;
                    dim_names = dim_names_test,
                )
                result_test = Regridders.regrid(reg_test, data_3D, dimensions3D)
                @test isa(result_test, ClimaCore.Fields.Field)
            end

            # Test valid vertical dimension names
            for z_name in ["z", "lev", "level", "plev", "height", "altitude"]
                reg_valid_z = Regridders.InterpolationsRegridder(
                    z_space;
                    dim_names = ("lon", "lat", z_name),
                )
                result_valid_z =
                    Regridders.regrid(reg_valid_z, data_3D, dimensions3D)
                @test isa(result_valid_z, ClimaCore.Fields.Field)
            end

            # Test error case: no vertical dimension name found
            @test_throws "Could not identify vertical dimension" begin
                reg_no_z = Regridders.InterpolationsRegridder(
                    z_space;
                    dim_names = ("latitude", "longitude", "pressure"),
                )
                Regridders.regrid(reg_no_z, data_3D, dimensions3D)
            end
        end
    end

end

@testset "InterpolationsRegridderXYZPoint" begin
    helem = (10, 10)
    Nq = 4
    zelem = 10
    FT = Float64 # test for Float64

    x, y, z = collect(0.0:1:5), collect(0.0:1:6), collect(0.0:1:7)

    dimensions3D = (x, y, z)
    size3D = (6, 7, 8)

    data_x3D = zeros(size3D)
    data_y3D = zeros(size3D)
    data_z3D = zeros(size3D)

    for i in 1:length(x)
        for j in 1:length(y)
            for k in 1:length(z)
                data_x3D[i, j, k] = x[i]
                data_y3D[i, j, k] = y[j]
                data_z3D[i, j, k] = z[k]
            end
        end
    end
    # create the box space with helper function
    spaces = make_box_space(Float64; context)
    # create interpolation object with InterpolationsRegridder for XYZPoint object
    reg_box = Regridders.InterpolationsRegridder(spaces)

    regridded_x = Regridders.regrid(reg_box, data_x3D, dimensions3D)

    regridded_y = Regridders.regrid(reg_box, data_y3D, dimensions3D)

    regridded_z = Regridders.regrid(reg_box, data_z3D, dimensions3D)
    # repeat the regrid with in place method, and check that the result is the same
    regridded_x_inplace = zeros(axes(regridded_x))
    regridded_y_inplace = zeros(axes(regridded_y))
    regridded_z_inplace = zeros(axes(regridded_z))

    Regridders.regrid!(
        regridded_x_inplace,
        reg_box,
        FT.(data_x3D),
        map(x -> FT.(x), dimensions3D),
    )
    Regridders.regrid!(
        regridded_y_inplace,
        reg_box,
        FT.(data_y3D),
        map(x -> FT.(x), dimensions3D),
    )
    Regridders.regrid!(
        regridded_z_inplace,
        reg_box,
        FT.(data_z3D),
        map(x -> FT.(x), dimensions3D),
    )

    @test regridded_x == regridded_x_inplace
    @test regridded_y == regridded_y_inplace
    @test regridded_z == regridded_z_inplace

    err_x = abs.(reg_box.coordinates.x .- regridded_x)
    err_y = abs.(reg_box.coordinates.y .- regridded_y)
    err_z = abs.(reg_box.coordinates.z .- regridded_z)

    @test maximum(err_x) < 1e-5
    @test maximum(err_y) < 1e-5
    @test maximum(err_z) < 1e-5
end

@testset "TempestRegridder" begin
    # TempestRemap is broken on Windows: https://github.com/ClimateGlobalChange/tempestremap/issues/121
    Sys.iswindows() && return
    for FT in (Float32, Float64)
        data_path = joinpath(@__DIR__, "test_data", "era5_1979_1.0x1.0_lai.nc")
        ds = NCDatasets.NCDataset(data_path, "r")
        original_max = maximum(ds["lai_lv"][:, :, 1])
        original_min = minimum(ds["lai_lv"][:, :, 1])
        test_time = ds["time"][1]
        close(ds)
        test_space = make_spherical_space(FT; context).horizontal
        regrid_dir = nothing
        if ClimaComms.iamroot(context)
            regrid_dir = mktempdir()
        end
        regrid_dir = ClimaComms.bcast(context, regrid_dir)
        ClimaComms.barrier(context)
        regridder = Regridders.TempestRegridder(
            test_space,
            "lai_lv",
            data_path;
            regrid_dir,
        )
        ClimaComms.barrier(context)
        regridded_field = Regridders.regrid(regridder, test_time)
        regridded_max = maximum(regridded_field)
        regridded_min = minimum(regridded_field)
        @test original_max >= regridded_max
        @test original_min <= regridded_min
    end
end

@testset "AreaWeightedRegridder" begin
    (; AreaWeightedRegridder, regrid) = Regridders
    lon, lat = -157.5:45:157.5, -60.0:60:60
    source = (lon, lat)

    @testset "Overlaps and total variance ($FT)" for FT in (Float32, Float64)
        target = (lon .+ 11.25, lat)
        values = zeros(FT, 8, 3)
        values[1, :] .= 5
        weights = ones(FT, 8, 3)
        weights[end, :] .= 0.5
        variances = fill(FT(4), 8, 3)
        variances[1, :] .= 9

        # [146.25°, 191.25°] overlaps the last and first cells 3:1.
        # With half coverage in the last cell, their weights are 3:2.
        reg = AreaWeightedRegridder(target; weights)
        means = regrid(reg, values, source)
        @test means isa Matrix{Float64}
        @test means[end, 2] ≈ 2
        strict = AreaWeightedRegridder(target; weights, min_coverage = 0.7)
        @test_throws ArgumentError regrid(strict, values, source)

        # Within and between variances are both 6. A large common offset
        # exposes cancellation in a difference of raw second moments.
        values .+= FT === Float32 ? FT(2^20) : FT(2^40)
        data = (; values, variances, weights)
        pooled = AreaWeightedRegridder(target; statistic = :std)
        @test regrid(pooled, data, source)[end, 2] ≈ sqrt(12)
        fine = AreaWeightedRegridder(
            (-168.75:22.5:168.75, -75:30:75);
            statistic = :std,
        )
        @test regrid(fine, data, source)[1, 1] ≈ 3
    end

    @testset "Full longitude and spherical area" begin
        # The cut at 11.25° splits one source cell into two pieces.
        reg = AreaWeightedRegridder(([-168.75], [-45.0, 45.0]))
        values = zeros(8, 3)
        values[5, :] .= 8
        @test regrid(reg, values, source) ≈ ones(1, 2)
        # Polar half cells extend from ±45° to the poles.
        values .= 1
        values[:, 2] .= 0
        @test regrid(reg, values, (lon, -90:90:90)) ≈ fill(1 - sind(45), 1, 2)
    end

    @testset "Descending latitude" begin
        # All inputs vary with latitude, so an unflipped one changes the result.
        values = [i + 10.0 * j^2 for i in 1:8, j in 1:3]
        weights = [0.2 * j for i in 1:8, j in 1:3]
        variances = [i * j / 2 for i in 1:8, j in 1:3]
        flip(a) = reverse(a; dims = 2)
        flipped = (lon, reverse(lat))
        kwargs = (; statistic = :std)
        up = AreaWeightedRegridder((lon, [-45.0, 45.0]); weights, kwargs...)
        down = AreaWeightedRegridder(
            (lon, [45.0, -45.0]);
            weights = flip(weights),
            kwargs...,
        )
        expected = regrid(up, (; values, variances), source)
        @test !(expected ≈ flip(expected))
        data = (; values = flip(values), variances = flip(variances))
        @test regrid(down, data, flipped) == flip(expected)
    end

    @testset "Missing pixels and fallback" begin
        values = Union{Missing, Float64}[1, NaN, 9, 9, 5, 9, 9, missing]
        data = repeat(values, 1, 3)
        weights = falses(8, 3)
        weights[[1, 2, 5, 8], 2] .= true
        globe =
            AreaWeightedRegridder(([0.0], [0.0]); weights, fallback = :nearest)
        @test only(regrid(globe, data, source)) ≈ 3
        @test_throws ArgumentError regrid(globe, fill(NaN, 8, 3), source)
        # The last column wraps to the first; ties select the first donor.
        nearest = AreaWeightedRegridder(source; weights, fallback = :nearest)
        expected = [1, 1, 1, 5, 5, 5, 1, 1]
        @test regrid(nearest, data, source) == repeat(expected, 1, 3)
        center = AreaWeightedRegridder(source; weights, fallback = :center)
        selected = zeros(8, 3)
        selected[[1, 5], 2] .= (1, 5)
        @test regrid(center, data, source) == selected

        # An empty footprint straddles the edge between pixels 4 and 5.
        # The nearest source switches sides outside the 0.001-pixel tie band.
        samples = fill(NaN, 8, 3)
        samples[3, :] .= 3
        samples[6, :] .= 6
        for (offset, expected) in ((0.0, 6), (-0.0005, 6), (-0.002, 3))
            target = (lon .+ 45 * (0.5 + offset), lat)
            reg = AreaWeightedRegridder(target; fallback = :nearest)
            @test regrid(reg, samples, source)[4, 2] == expected
        end
    end

    @testset "Input validation" begin
        reg = AreaWeightedRegridder(source)
        values = ones(8, 3)
        @test_throws ArgumentError regrid(reg, values, (reverse(lon), lat))
        @test_throws ArgumentError regrid(
            reg,
            values,
            (lon, [-60, missing, 60]),
        )
        @test_throws ArgumentError regrid(
            reg,
            (; values, weight = values),
            source,
        )
        @test_throws ArgumentError regrid(reg, (; variance = values), source)
        @test regrid(reg, (; values, variances = fill(NaN, 8, 3)), source) ==
              values
        @test_throws ArgumentError regrid(reg, values, (lon, [-60, 1, 60]))
        @test_throws DimensionMismatch regrid(reg, zeros(3, 8), source)
        @test_throws DimensionMismatch regrid(
            reg,
            (; values, variances = zeros(1, 1)),
            source,
        )
        @test_throws ArgumentError regrid(
            reg,
            (; values, weights = fill(1.1, 8, 3)),
            source,
        )
        @test_throws ArgumentError regrid(
            AreaWeightedRegridder(source; statistic = :std),
            (; values, variances = -values),
            source,
        )
        @test_throws ArgumentError AreaWeightedRegridder(
            source;
            statistic = :sum,
        )
    end

    @testset "Caps and SpaceVaryingInput ($FT)" for FT in (Float32, Float64)
        local_context = ClimaComms.SingletonCommsContext(ClimaComms.device())
        space = make_spherical_space(FT; context = local_context).horizontal
        coords = ClimaCore.Fields.coordinate_field(space)
        λ, φ = Array(parent(coords.long)), Array(parent(coords.lat))
        seam = (abs.(λ) .== 180) .& iszero.(φ)
        @test any(seam) && any(φ .== 90) && any(φ .== -90)

        # The cap at the dateline overlaps equal parts of two coarse cells
        # but contains neither center. Between-cell variance is 4.
        values = zeros(FT, 8, 3)
        values[1, :] .= 4
        field = regrid(
            AreaWeightedRegridder(space; fallback = :center),
            values,
            source,
        )
        @test all(≈(2), Array(parent(field))[seam])
        kwargs = (; statistic = :std, fallback = :center)
        spread = AreaWeightedRegridder(space; kwargs...)
        data = (; values, variances = fill(FT(9), 8, 3))
        field = regrid(spread, data, source)
        @test all(≈(sqrt(FT(13))), Array(parent(field))[seam])
        # A cap smaller than the row spacing can miss every row center.
        plain = AreaWeightedRegridder(space)
        @test all(==(1), Array(parent(regrid(plain, ones(8, 3), source))))
        data = (; values = ones(8, 3), variances = fill(9.0, 8, 3))
        @test all(≈(3), Array(parent(regrid(spread, data, source))))
        # Even an odd number of longitude cells covers a complete pole row.
        polar_lon = range(-180 + 180 / 169, step = 360 / 169, length = 169)
        polar = zeros(169, 180)
        polar[85, end] = 169
        pole = regrid(plain, polar, (polar_lon, -89.5:89.5))
        polar[:, end] .= 1
        expected = regrid(plain, polar, (polar_lon, -89.5:89.5))
        @test Array(parent(pole))[φ .== 90] ≈ Array(parent(expected))[φ .== 90]

        # Roundoff puts the last of 92 rows past 90°. With seven quadrature
        # points, caps of the nodes next to the pole contain it.
        fine = ClimaCore.CommonSpaces.CubedSphereSpace(
            FT;
            radius = 128,
            n_quad_points = 7,
            h_elem = 2,
            context = local_context,
        )
        rows = (0:2:358, range(-90, 90, length = 92))
        north = zeros(180, 92)
        north[:, end] .= 1
        caps = AreaWeightedRegridder(fine)
        lats = Array(parent(ClimaCore.Fields.coordinate_field(fine).lat))
        beside = 86 .< lats .< 87
        @test any(beside)
        @test all(>(0), Array(parent(regrid(caps, north, rows)))[beside])

        mktempdir() do dir
            path = joinpath(dir, "moments.nc")
            means = zeros(FT, 360, 180)
            fractions = zeros(FT, 360, 180)
            # Between-cell variance is 3 at the seam, 16 at the north pole.
            means[1, 91] = 4
            fractions[[1, 360], 91] .= (0.75, 0.25)
            means[50, end] = 8
            fractions[[50, 230], end] .= 1
            NCDatasets.NCDataset(path, "c") do ds
                dims = ("lon", "lat")
                NCDatasets.defVar(ds, "lon", collect(-179.5:179.5), ("lon",))
                NCDatasets.defVar(ds, "lat", collect(-89.5:89.5), ("lat",))
                NCDatasets.defVar(ds, "mean", means, dims)
                NCDatasets.defVar(ds, "var", fill(FT(9), size(means)), dims)
                NCDatasets.defVar(ds, "frac", fractions, dims)
            end
            (; SpaceVaryingInput) = ClimaUtilities.SpaceVaryingInputs
            ext =
                Base.get_extension(ClimaUtilities, :ClimaUtilitiesNCDatasetsExt)
            open_ncfiles = ext.NCFileReaderExt.OPEN_NCFILES
            field = SpaceVaryingInput(
                path,
                ["mean", "var", "frac"],
                space;
                regridder_type = :AreaWeightedRegridder,
                regridder_kwargs = kwargs,
                compose_function = (values, variances, weights) ->
                    (; values, variances, weights),
            )
            @test !haskey(open_ncfiles, [path])
            @test eltype(field) == FT
            @test axes(field) == space
            σ = Array(parent(field))
            @test all(≈(sqrt(FT(12))), σ[seam])
            @test all(≈(5), σ[φ .== 90])
            @test all(iszero, σ[φ .== -90])

            # One reader supplies both uses of the variance map.
            repeated = SpaceVaryingInput(
                path,
                ["var", "mean", "var"],
                space;
                regridder_type = :AreaWeightedRegridder,
                compose_function = (a, b, c) -> a .+ c,
            )
            @test all(==(FT(18)), Array(parent(repeated)))
            @test !haskey(open_ncfiles, [path])

            # Readers are keyed by name, so one name cannot span two files.
            other = joinpath(dir, "other.nc")
            cp(path, other)
            @test_throws ErrorException SpaceVaryingInput(
                [path, other],
                ["mean", "mean"],
                space;
                regridder_type = :AreaWeightedRegridder,
                compose_function = +,
            )

            # Both construction and snapshot failures release the file.
            for (bad_kwargs, err) in (
                ((; statistic = :invalid), ArgumentError),
                ((; weights = ones(1, 1)), DimensionMismatch),
            )
                @test_throws err SpaceVaryingInput(
                    path,
                    "mean",
                    space;
                    regridder_type = :AreaWeightedRegridder,
                    regridder_kwargs = bad_kwargs,
                )
                @test !haskey(open_ncfiles, [path])
            end
        end
    end
end
