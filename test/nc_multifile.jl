using Dates
using Test

import ClimaUtilities
using NCDatasets

const NCFileReaderExt =
    Base.get_extension(ClimaUtilities, :ClimaUtilitiesNCDatasetsExt).NCFileReaderExt

# Make a file where myvar is 10f + t at the t-th of file_dates and timefirst is
# myvar with time as its first dimension. Time is unlimited so that a file can
# have no dates
function make_file(path, file_dates, f; lon = [0.0, 1.0])
    NCDataset(path, "c") do nc
        defDim(nc, "time", Inf)
        defVar(nc, "lon", lon, ("lon",))
        defVar(
            nc,
            "time",
            Float64,
            ("time",),
            attrib = ["units" => "days since 2000-01-01"],
        )
        defVar(nc, "myvar", Float64, ("lon", "time"))
        defVar(nc, "timefirst", Float64, ("time", "lon"))
        times = 1:length(file_dates)
        values = [10.0f + t for _ in lon, t in times]
        nc["time"][times] = file_dates
        nc["myvar"][:, times] = values
        nc["timefirst"][times, :] = permutedims(values)
    end
    return path
end

@testset "MultiFileVariable" begin
    data_dir = mktempdir()
    dates = [DateTime(2000, 1, d) for d in 1:5]
    # Files with 2, 0 and 3 dates
    paths = [
        make_file(joinpath(data_dir, "file_$f.nc"), dates[range], f) for
        (f, range) in enumerate((1:2, 3:2, 3:5))
    ]
    myvar = [11.0, 12.0, 31.0, 32.0, 33.0]

    ds = NCFileReaderExt.MultiFileDataset(paths; aggdim = "time")

    @testset "dimnames" begin
        @test NCFileReaderExt.dimnames(ds["myvar"]) == ("lon", "time")
        @test NCFileReaderExt.dimnames(ds["timefirst"]) == ("time", "lon")
    end

    @testset "Array" begin
        @test Array(ds["lon"]) == [0.0, 1.0]
        # A joined variable cannot be read as a whole
        @test_throws ArgumentError Array(ds["myvar"])
    end

    @testset "getindex" begin
        @test [ds["myvar"][:, t] for t in eachindex(dates)] == [[v, v] for v in myvar]
        @test [ds["timefirst"][t, :] for t in eachindex(dates)] == [[v, v] for v in myvar]
        @test ds["myvar"][2, 4] == 32.0
        # The index along aggdim must be a single integer
        @test_throws TypeError ds["myvar"][:, 2:3]

        # A variable that is not joined is indexed directly
        @test ds["lon"][2:2] == [1.0]
        single = NCFileReaderExt.MultiFileDataset(paths[3:3])
        @test single["myvar"][:, 2:3] == [32.0 33.0; 32.0 33.0]
        close(single)
    end

    close(ds)
end

@testset "MultiFileDataset" begin
    data_dir = mktempdir()
    dates = [DateTime(2000, 1, d) for d in 1:5]
    # Files with 2, 0 and 3 dates
    paths = [
        make_file(joinpath(data_dir, "file_$f.nc"), dates[range], f) for
        (f, range) in enumerate((1:2, 3:2, 3:5))
    ]

    @testset "constructor" begin
        ds = NCFileReaderExt.MultiFileDataset(paths; aggdim = "time")
        @test length(ds.datasets) == length(paths)
        @test all(isopen, ds.datasets)
        close(ds)

        ds = NCFileReaderExt.MultiFileDataset(paths[1:1])
        @test isnothing(ds.aggdim)
        close(ds)

        @test_throws "tiem is not a dimension" NCFileReaderExt.MultiFileDataset(
            paths;
            aggdim = "tiem",
        )
        missing_path = joinpath(data_dir, "missing.nc")
        @test_throws NCDatasets.NetCDFError NCFileReaderExt.MultiFileDataset(
            [paths[1], missing_path];
            aggdim = "time",
        )
    end

    @testset "keys" begin
        ds = NCFileReaderExt.MultiFileDataset(paths; aggdim = "time")
        @test collect(keys(ds)) == ["lon", "time", "myvar", "timefirst"]
        close(ds)
    end

    @testset "getindex" begin
        ds = NCFileReaderExt.MultiFileDataset(paths; aggdim = "time")
        @test ds["myvar"] === ds["myvar"]
        @test ds["myvar"].aggdim_index == 2
        @test ds["myvar"].first_indices == [1, 3, 3]
        @test ds["timefirst"].aggdim_index == 1
        # Variables without the time dimension are read from the first file
        @test ds["lon"].aggdim_index == 0
        @test length(ds["lon"].variables) == 1
        close(ds)

        # Without aggdim, no variable is joined, even one with a time dimension
        ds = NCFileReaderExt.MultiFileDataset(paths[3:3])
        @test ds["myvar"].aggdim_index == 0
        close(ds)

        other_lon = make_file(
            joinpath(data_dir, "file_lon.nc"),
            [DateTime(2000, 2, 1)],
            4;
            lon = [0.0, 1.0, 2.0],
        )
        ds = NCFileReaderExt.MultiFileDataset(
            [paths[1], other_lon];
            aggdim = "time",
        )
        @test_throws "does not have the same dimensions" ds["myvar"]
        close(ds)
    end

    @testset "close" begin
        ds = NCFileReaderExt.MultiFileDataset(paths; aggdim = "time")
        close(ds)
        @test !any(isopen, ds.datasets)
        # Closing again does nothing
        close(ds)
        @test !any(isopen, ds.datasets)
    end

    @testset "read_available_dates" begin
        ds = NCFileReaderExt.MultiFileDataset(paths; aggdim = "time")
        @test NCFileReaderExt.read_available_dates(ds, "time") == dates
        close(ds)
    end
end

@testset "Reads match NCDatasets" begin
    data_dir = mktempdir()
    dates = [DateTime(2000, 1, d) for d in 1:6]
    # Files with 1, 0, 3 and 2 dates of random data, where packed_var has a
    # different scale_factor and add_offset in each file
    paths = map(enumerate((1:1, 2:1, 2:4, 5:6))) do (f, range)
        path = joinpath(data_dir, "file_$f.nc")
        n = length(range)
        NCDataset(path, "c") do nc
            defDim(nc, "time", n)
            defVar(nc, "lon", Float32[0, 1, 2], ("lon",))
            defVar(nc, "lat", Float32[-1, 1], ("lat",))
            defVar(
                nc,
                "time",
                Int32,
                ("time",),
                attrib = [
                    "units" => "seconds since 1970-01-01",
                    "calendar" => "proleptic_gregorian",
                ],
            )
            dims = ("lon", "lat", "time")
            defVar(nc, "float64_var", Float64, dims)
            defVar(
                nc,
                "float32_var",
                Float32,
                dims,
                fillvalue = NaN32,
                attrib = ["missing_value" => Float64(floatmax(Float32))],
            )
            defVar(
                nc,
                "packed_var",
                Int16,
                dims,
                attrib = ["scale_factor" => 0.1f, "add_offset" => 10.0f],
            )
            defVar(nc, "timefirst_var", Float64, ("time", "lon"))

            nc["time"][1:n] = dates[range]
            nc["float64_var"][:, :, 1:n] = rand(3, 2, n)
            # The fill value and the missing value are read as missing
            values = rand(Float32, 3, 2, n)
            values[1, 1, :] .= NaN32
            values[2, 1, :] .= floatmax(Float32)
            nc["float32_var"][:, :, 1:n] = values
            variable(nc, "packed_var")[:, :, 1:n] =
                rand(Int16(0):Int16(1000), 3, 2, n)
            nc["timefirst_var"][1:n, :] = rand(n, 3)
        end
        return path
    end

    ds = NCFileReaderExt.MultiFileDataset(paths; aggdim = "time")
    NCDataset(paths; aggdim = "time") do nc
        @test NCFileReaderExt.read_available_dates(ds, "time") == nc["time"][:]
        for name in ("lon", "lat")
            @test Array(ds[name]) == nc[name][:]
            @test typeof(Array(ds[name])) == typeof(nc[name][:])
        end
        # isequal so that missing values compare equal
        for name in ("float64_var", "float32_var", "packed_var")
            for t in eachindex(dates)
                @test isequal(ds[name][:, :, t], nc[name][:, :, t])
                @test typeof(ds[name][:, :, t]) == typeof(nc[name][:, :, t])
            end
        end
        for t in eachindex(dates)
            @test ds["time"][t] == nc["time"][t]
            @test ds["timefirst_var"][t, :] == nc["timefirst_var"][t, :]
        end
    end
    close(ds)
end
