using Test

import ClimaUtilities
import ClimaUtilities: Regridders, DataHandling
import ClimaUtilities.InterpolationMethods:
    LinearInterpolation, NearestNeighbor, Throw, Flat, Linear, Periodic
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

@testset "StencilRegridder" begin
    to_intp(::LinearInterpolation) = Interpolations.Linear()
    to_intp(::NearestNeighbor) = Interpolations.Constant()
    to_intp(::Throw) = Interpolations.Throw()
    to_intp(::Flat) = Interpolations.Flat()
    to_intp(::Linear) = Interpolations.Line()
    to_intp(::Periodic) = Interpolations.Periodic()

    # Regrid with StencilRegridder and with the equivalent InterpolationsRegridder
    function test_matches_interpolations(space, data, dims, methods; kwargs...)
        stencil_reg = Regridders.StencilRegridder(
            space,
            data,
            dims;
            interpolation_method = methods,
            kwargs...,
        )
        intp_reg = Regridders.InterpolationsRegridder(
            space;
            interpolation_method = to_intp(first(methods)),
            extrapolation_bc = map(m -> to_intp(m.extrapolation_bc), methods),
            kwargs...,
        )
        stencil = parent(Regridders.regrid(stencil_reg, data))
        intp = parent(Regridders.regrid(intp_reg, data, dims))
        FT = eltype(stencil)
        if first(methods) isa NearestNeighbor
            @test stencil == intp
        else
            @test maximum(abs.(stencil .- intp)) <=
                  20 * eps(FT) * maximum(abs, intp)
        end
    end

    lon, lat = collect(-180.0:10:180), collect(-90.0:10:90)
    z = collect(0.0:0.1:1.0)
    # Partial coverage of the target domain to test extrapolation
    lon_in, lat_in, z_in =
        collect(-170.0:7:170), collect(-80.0:9:80), collect(0.2:0.15:0.8)
    cell_lon = collect(5.0:10:355)
    data_types = (Int8, Float32, Float64)
    rand_data(T, dims) = rand(T, map(length, dims))

    for FT in (Float32, Float64)
        spaces = make_spherical_space(FT; context)
        hspace, hybrid = spaces.horizontal, spaces.hybrid
        surface = ClimaCore.Spaces.level(hybrid, 1)
        box = make_box_space(FT; context)
        zspace = make_z_only_space(FT; context)

        for M in (LinearInterpolation, NearestNeighbor), T in data_types
            # LatLong
            for (dims, bcs) in (
                ((lon, lat), (Periodic(), Flat())),
                ((lon_in, lat_in), (Periodic(), Flat())),
                ((lon_in, lat_in), (Linear(), Flat())),
                ((lon_in, lat_in), (Flat(), Periodic())),
                ((lon, lat), (Throw(), Throw())),
                ((cell_lon, lat_in), (Periodic(), Flat())),
            )
                data = rand_data(T, dims)
                test_matches_interpolations(hspace, data, dims, map(M, bcs))
            end

            # LatLongZ, also on a 2D space with 2D and 3D data
            for (dims, bcs) in (
                ((lon, lat, z), (Periodic(), Flat(), Throw())),
                ((cell_lon, lat_in, z_in), (Periodic(), Linear(), Flat())),
                ((lon_in, lat, z_in), (Flat(), Throw(), Linear())),
            )
                data = rand_data(T, dims)
                test_matches_interpolations(hybrid, data, dims, map(M, bcs))
                test_matches_interpolations(surface, data, dims, map(M, bcs))
                data2D = rand_data(T, dims[1:2])
                test_matches_interpolations(
                    surface,
                    data2D,
                    dims[1:2],
                    map(M, bcs),
                )
            end

            # XYZ
            x, y = collect(0.0:0.2:1.0), collect(0.1:0.1:0.9)
            for (dims, bcs) in (
                ((x, y, z), (Flat(), Flat(), Throw())),
                ((x, y, z_in), (Linear(), Flat(), Flat())),
            )
                data = rand_data(T, dims)
                test_matches_interpolations(box, data, dims, map(M, bcs))
            end

            # Z, with 1D and 3D data
            for (dims, bc) in (((z,), Throw()), ((z_in,), Linear()))
                data = rand_data(T, dims)
                test_matches_interpolations(zspace, data, dims, (M(bc),))
            end
            dims = (z, lon, lat)
            test_matches_interpolations(
                zspace,
                rand_data(T, dims),
                dims,
                (M(Throw()),);
                dim_names = ("z", "lon", "lat"),
            )
        end

        # Decreasing dimensions give the same values as increasing ones
        for M in (LinearInterpolation, NearestNeighbor)
            interpolation_method = map(M, (Periodic(), Flat(), Linear()))
            dims = (cell_lon, lat_in, z_in)
            data = rand_data(Float32, dims)
            reversed = (
                reverse(data; dims = (1, 3)),
                (reverse(cell_lon), lat_in, reverse(z_in)),
            )
            increasing, decreasing =
                map(((data, dims), reversed)) do (data, dims)
                    reg = Regridders.StencilRegridder(
                        hybrid,
                        data,
                        dims;
                        interpolation_method,
                    )
                    return Regridders.regrid(reg, data)
                end
            @test increasing == decreasing
        end

        # Ties go to the larger coordinate: the target points are halfway between data
        # points with values 0 and 1
        coords = ClimaCore.Fields.coordinate_field(zspace)
        z_target = Array(parent(coords.z))[:]
        h = FT(2)^-8
        z_ties = sort(vcat(z_target .- h, z_target .+ h))
        @test all(z_target .- (z_target .- h) .== (z_target .+ h) .- z_target)
        tie_data = Float64.(isodd.(1:length(z_ties)))
        reg = Regridders.StencilRegridder(
            zspace,
            tie_data,
            (z_ties,);
            interpolation_method = NearestNeighbor(Throw()),
        )
        @test all(==(0), Array(parent(Regridders.regrid(reg, tie_data))))

        # A single method is used for all the dimensions, and methods can be mixed
        lat_only = [y for _ in lon, y in lat]
        reg = Regridders.StencilRegridder(
            hspace,
            lat_only,
            (lon, lat);
            interpolation_method = LinearInterpolation(Flat()),
        )
        @test reg.interpolation_method ==
              (LinearInterpolation(Flat()), LinearInterpolation(Flat()))
        data = rand_data(Int8, (lon, lat, z))
        reg = Regridders.StencilRegridder(hybrid, data, (lon, lat, z))
        @test reg.interpolation_method == (
            LinearInterpolation(Periodic()),
            LinearInterpolation(Flat()),
            LinearInterpolation(Throw()),
        )
        mixed = Regridders.StencilRegridder(
            hspace,
            lat_only,
            (lon, lat);
            interpolation_method = (
                NearestNeighbor(Periodic()),
                LinearInterpolation(Flat()),
            ),
        )
        regridded = Regridders.regrid(mixed, lat_only)
        target_lat = ClimaCore.Fields.coordinate_field(hspace).lat
        @test maximum(abs.(regridded .- target_lat)) <= 1e-3

        # Linear extrapolation along several dimensions is multilinear
        x, y = collect(0.2:0.1:0.8), collect(0.3:0.2:0.7)
        xy = [a * b for a in x, b in y, _ in z]
        multilinear = Regridders.StencilRegridder(
            box,
            xy,
            (x, y, z);
            interpolation_method = (
                LinearInterpolation(Linear()),
                LinearInterpolation(Linear()),
                LinearInterpolation(Flat()),
            ),
        )
        regridded = Regridders.regrid(multilinear, xy)
        box_coords = ClimaCore.Fields.coordinate_field(box)
        @test maximum(abs.(regridded .- box_coords.x .* box_coords.y)) <=
              100 * eps(FT)

        # regrid! writes the same values as regrid
        dest = ClimaCore.Fields.zeros(hybrid)
        Regridders.regrid!(dest, reg, data)
        @test dest == Regridders.regrid(reg, data)

        # Errors
        @test_throws "constructed for data" Regridders.regrid(
            reg,
            Float32.(data),
        )
        @test_throws "constructed for data" Regridders.regrid(
            reg,
            rand_data(Int8, (lon, lat, z_in)),
        )
        @test_throws "The data has size" Regridders.StencilRegridder(
            hybrid,
            data,
            (lon, lat, z_in),
        )
        @test_throws DomainError Regridders.StencilRegridder(
            hybrid,
            rand_data(Float64, (lon, lat, z_in)),
            (lon, lat, z_in),
        )
        @test_throws "monotonically" Regridders.StencilRegridder(
            zspace,
            rand_data(Float64, (z,)),
            (circshift(z, 1),),
        )
        @test_throws "StencilRegridder supports" Regridders.StencilRegridder(
            hspace,
            lat_only,
            (lon, lat);
            interpolation_method = Interpolations.Constant(),
        )
        @test_logs (:warn, r"dim_names not provided") Regridders.StencilRegridder(
            zspace,
            rand_data(Float64, (lon, lat, z)),
            (lon, lat, z),
        )
    end
end
