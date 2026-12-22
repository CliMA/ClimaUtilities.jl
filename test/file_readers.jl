using Artifacts
using Dates
using Test

import ClimaUtilities
import ClimaUtilities.FileReaders
using NCDatasets

include("TestTools.jl")

@testset "DataSource" begin
    data_dir = mktempdir()
    zs = Float64[1, 2, 3]
    times = [DateTime(2000, 1, 1), DateTime(2000, 1, 2)]
    # myvar holds zs .* t at the t-th time, or zs without times
    make_source_file(name, times) = write_column_file(
        joinpath(data_dir, name);
        z = zs,
        dates = times,
        variables = [
            "myvar" => isnothing(times) ? zs : zs .* (1:length(times))',
        ],
    )

    # Static single file: no time dimension
    static_path = make_source_file("ds_static.nc", nothing)
    src = FileReaders.DataSource(static_path, "myvar")
    @test src.file_paths == [static_path]
    @test src.varname == "myvar"
    @test isempty(src.available_dates)
    @test src.time_index == -1
    @test src.z_name == "z"
    @test src.dataset_kwargs == ()

    # Time-varying single file
    tv_path = make_source_file("ds_tv.nc", times)
    src = FileReaders.DataSource(tv_path, "myvar")
    @test src.available_dates == times
    @test src.time_index == 2

    # Sources built independently compare equal; time_transform changes the
    # dates
    @test src == FileReaders.DataSource(tv_path, "myvar")
    @test hash(src) == hash(FileReaders.DataSource(tv_path, "myvar"))
    shifted = FileReaders.DataSource(
        tv_path,
        "myvar";
        time_transform = d -> d + Day(1),
    )
    @test shifted.available_dates == times .+ Day(1)
    @test shifted != src

    # Multiple files joined along the time dimension
    split_paths = [
        make_source_file("ds_split_t$t.nc", [times[t]]) for
        t in eachindex(times)
    ]
    src = FileReaders.DataSource(split_paths, "myvar")
    @test src.available_dates == times
    @test src.time_index == 2
    @test src.dataset_kwargs == (:aggdim => "time", :deferopen => false)

    # Coordinates must be consistent across files
    mismatch_path = write_column_file(
        joinpath(data_dir, "ds_mismatch.nc");
        z = zs .+ 0.5,
        dates = [times[2]],
        variables = ["myvar" => reshape(zs, :, 1)],
    )
    @test_throws "does not match" FileReaders.DataSource(
        [first(split_paths), mismatch_path],
        "myvar",
    )

    # A "date" dimension holding yyyymmdd integers
    date_path = joinpath(data_dir, "ds_yyyymmdd.nc")
    NCDataset(date_path, "c") do nc
        defVar(nc, "date", [20000101, 20000102], ("date",))
        defVar(nc, "myvar", [1.0, 2.0], ("date",))
    end
    src = FileReaders.DataSource(date_path, "myvar")
    @test src.available_dates == times
    @test src.time_index == 1

    # A "valid_time" dimension
    valid_time_path = joinpath(data_dir, "ds_valid_time.nc")
    NCDataset(valid_time_path, "c") do nc
        defVar(nc, "valid_time", times, ("valid_time",))
        defVar(nc, "myvar", [1.0, 2.0], ("valid_time",))
    end
    src = FileReaders.DataSource(valid_time_path, "myvar")
    @test src.available_dates == times
    @test src.time_index == 1

    # The dates and the joining dimension are those of myvar, not of another
    # time dimension in the files
    other_time_paths = map(eachindex(times)) do t
        path = joinpath(data_dir, "ds_other_time_t$t.nc")
        NCDataset(path, "c") do nc
            defVar(nc, "time", [DateTime(1990, 1, t)], ("time",))
            defVar(nc, "valid_time", [times[t]], ("valid_time",))
            defVar(nc, "myvar", [1.0], ("valid_time",))
        end
        return path
    end
    src = FileReaders.DataSource(first(other_time_paths), "myvar")
    @test src.available_dates == times[1:1]
    src = FileReaders.DataSource(other_time_paths, "myvar")
    @test src.available_dates == times
    @test src.dataset_kwargs == (:aggdim => "valid_time", :deferopen => false)

    # Two time dimensions
    two_times_path = joinpath(data_dir, "ds_two_times.nc")
    NCDataset(two_times_path, "c") do nc
        defVar(nc, "time", times, ("time",))
        defVar(nc, "t", times, ("t",))
        defVar(nc, "myvar", zeros(2, 2), ("time", "t"))
    end
    @test_throws "Could not find (unique) time dimension" FileReaders.DataSource(
        two_times_path,
        "myvar",
    )

    @test_throws "at least one path" FileReaders.DataSource(String[], "myvar")
    @test_throws "is not available" FileReaders.DataSource(static_path, "nope")
    @test_throws "not sorted" FileReaders.DataSource(
        make_source_file("ds_unsorted.nc", reverse(times)),
        "myvar",
    )
    @test_throws "not unique" FileReaders.DataSource(
        make_source_file("ds_duplicate.nc", [times[1], times[1]]),
        "myvar",
    )
    @test_throws "no temporal dimension" FileReaders.DataSource(
        [static_path, static_path],
        "myvar",
    )
end

@testset "DataSource vertical dimension" begin
    data_dir = mktempdir()
    zs = Float64[1, 2, 3]
    # myvar is defined over dims, each with a coordinate variable holding zs in
    # metres except for lon
    function make_dims_file(name, dims...)
        path = joinpath(data_dir, name)
        NCDataset(path, "c") do nc
            for dim in dims
                attrib = dim == "lon" ? [] : ["units" => "m"]
                defVar(nc, dim, zs, (dim,); attrib)
            end
            defVar(nc, "myvar", zeros(map(_ -> length(zs), dims)), dims)
        end
        return path
    end

    # The vertical dimension is detected case-insensitively
    detected_path = make_dims_file("z_detected.nc", "lon", "Level")
    @test FileReaders.DataSource(detected_path, "myvar").z_name == "Level"

    # A dimension with an unrecognized name is vertical only when given as
    # z_name, which is checked against the file
    custom_path = make_dims_file("z_custom.nc", "lon", "zed")
    @test isnothing(FileReaders.DataSource(custom_path, "myvar").z_name)
    src = FileReaders.DataSource(custom_path, "myvar"; z_name = "zed")
    @test src.z_name == "zed"
    @test_throws "is not available as a dimension" FileReaders.DataSource(
        custom_path,
        "myvar";
        z_name = "nope",
    )

    # Two candidates for the vertical dimension
    ambiguous_path = make_dims_file("z_ambiguous.nc", "lev", "height")
    @test_throws "multiple vertical dimensions" FileReaders.DataSource(
        ambiguous_path,
        "myvar",
    )
    src = FileReaders.DataSource(ambiguous_path, "myvar"; z_name = "height")
    @test src.z_name == "height"
end

@testset "DataSource vertical units" begin
    data_dir = mktempdir()

    # myvar is defined over z, which has the given units or none
    function make_units_file(name, units)
        path = joinpath(data_dir, name)
        NCDataset(path, "c") do nc
            attrib = isnothing(units) ? [] : ["units" => units]
            defVar(nc, "z", Float64[1, 2, 3], ("z",); attrib)
            defVar(nc, "myvar", zeros(3), ("z",))
        end
        return path
    end

    pressure_path = make_units_file("z_pressure.nc", "hPa")
    @test_throws "has units of pressure" FileReaders.DataSource(
        pressure_path,
        "myvar",
    )

    metres_path = make_units_file("z_metres.nc", "metres")
    @test_logs FileReaders.DataSource(metres_path, "myvar")
    km_path = make_units_file("z_km.nc", "km")
    @test_logs (:warn, r"has units km") FileReaders.DataSource(km_path, "myvar")
    no_units_path = make_units_file("z_no_units.nc", nothing)
    @test_logs (:warn, r"has no units") FileReaders.DataSource(
        no_units_path,
        "myvar",
    )
end

@testset "NCFileReader with time" begin
    # Start from a clean OPEN_NCFILES state
    FileReaders.close_all_ncfiles()
    PATH = joinpath(artifact"era5_example", "era5_t2m_sp_u10n_20210101.nc")
    NCDataset(PATH) do nc
        ncreader_sp = FileReaders.NCFileReader(PATH, "sp")
        ncreader_u = FileReaders.NCFileReader(PATH, "u10n")

        # Test that the underlying dataset is the same
        @test ncreader_u.dataset === ncreader_sp.dataset

        @test length(ncreader_u.available_dates) == 24
        @test length(ncreader_sp.available_dates) == 24

        @test FileReaders.available_dates(ncreader_u) ==
              ncreader_u.available_dates

        available_dates = ncreader_sp.available_dates
        @test available_dates[2] == DateTime(2021, 01, 01, 01)

        @test ncreader_sp.dimensions[1] == nc["lon"][:]
        @test ncreader_sp.dimensions[2] == nc["lat"][:]

        @test FileReaders.read(ncreader_u, DateTime(2021, 01, 01, 01)) ==
              nc["u10n"][:, :, 2]

        @test FileReaders.read(ncreader_sp, DateTime(2021, 01, 01, 01)) ==
              nc["sp"][:, :, 2]

        # Read it a second time to check that the cache works
        @test FileReaders.read(ncreader_u, DateTime(2021, 01, 01, 01)) ==
              nc["u10n"][:, :, 2]

        # Mutating a read should not corrupt the cache
        first_read = FileReaders.read(ncreader_u, DateTime(2021, 01, 01, 02))
        fill!(first_read, NaN)
        @test FileReaders.read(ncreader_u, DateTime(2021, 01, 01, 02)) ==
              nc["u10n"][:, :, 3]

        # Test read!
        dest = copy(nc["u10n"][:, :, 2])
        fill!(dest, 0)
        FileReaders.read!(dest, ncreader_u, DateTime(2021, 01, 01, 01))
        @test dest == nc["u10n"][:, :, 2]

        # Test that we need to close all the variables to close the file
        open_ncfiles =
            Base.get_extension(ClimaUtilities, :ClimaUtilitiesNCDatasetsExt).NCFileReaderExt.OPEN_NCFILES

        close(ncreader_sp)
        @test !isempty(open_ncfiles)
        close(ncreader_u)
        @test isempty(open_ncfiles)
    end

    # Test times split across multiple files
    PATHS = [
        joinpath(@__DIR__, "test_data", "era5_1979_1.0x1.0_lai.nc"),
        joinpath(@__DIR__, "test_data", "era5_1980_1.0x1.0_lai.nc"),
    ]
    NCDataset(PATHS, aggdim = "time") do nc
        ncreader_agg = FileReaders.NCFileReader(PATHS, "lai_lv")
        @test FileReaders.available_dates(ncreader_agg) == nc["time"][:]
        @test length(FileReaders.available_dates(ncreader_agg)) == 104
        close(ncreader_agg)
    end
end

@testset "NCFileReader with multiple files" begin
    FileReaders.close_all_ncfiles()
    open_ncfiles =
        Base.get_extension(ClimaUtilities, :ClimaUtilitiesNCDatasetsExt).NCFileReaderExt.OPEN_NCFILES

    data_dir = mktempdir()
    dates = [DateTime(2000, 1, d) for d in 1:6]
    # Make a file where myvar is 10f + t at the t-th of file_dates
    function make_file(name, file_dates, f)
        path = joinpath(data_dir, name)
        NCDataset(path, "c") do nc
            defVar(nc, "lon", [0.0, 1.0], ("lon",))
            defVar(nc, "time", file_dates, ("time",))
            values = [10.0f + t for _ in 1:2, t in eachindex(file_dates)]
            defVar(nc, "myvar", values, ("lon", "time"))
        end
        return path
    end
    # Files with 1, 3 and 2 dates
    paths = [
        make_file("multi_$f.nc", dates[range], f) for
        (f, range) in enumerate((1:1, 2:4, 5:6))
    ]
    myvar = [11.0, 21.0, 22.0, 23.0, 31.0, 32.0]

    reader = FileReaders.NCFileReader(paths, "myvar")
    @test FileReaders.available_dates(reader) == dates
    @test [FileReaders.read(reader, date) for date in dates] == [[v, v] for v in myvar]

    # Readers of the same files share one dataset, which stays open while one
    # of them is open, even after failed constructions
    kept = FileReaders.NCFileReader(paths, "myvar")
    @test kept.dataset === reader.dataset
    close(reader)
    static_path = joinpath(data_dir, "multi_static.nc")
    NCDataset(static_path, "c") do nc
        defVar(nc, "lon", [0.0, 1.0], ("lon",))
        defVar(nc, "myvar", [1.0, 2.0], ("lon",))
    end
    no_myvar_path = joinpath(data_dir, "multi_no_myvar.nc")
    NCDataset(no_myvar_path, "c") do nc
        defVar(nc, "lon", [0.0, 1.0], ("lon",))
        defVar(nc, "time", [DateTime(2000, 1, 7)], ("time",))
    end
    @test_throws NCDatasets.NetCDFError FileReaders.NCFileReader(paths, "nope")
    # Only the last file does not have myvar
    @test_throws NCDatasets.NetCDFError FileReaders.NCFileReader(
        [paths; no_myvar_path],
        "myvar",
    )
    @test_throws "not sorted in time" FileReaders.NCFileReader(
        reverse(paths),
        "myvar",
    )
    @test_throws "repeated dates" FileReaders.NCFileReader(
        [paths[1], paths[1]],
        "myvar",
    )
    @test_throws "no temporal dimension" FileReaders.NCFileReader(
        [static_path, static_path],
        "myvar",
    )
    @test FileReaders.read(kept, dates[end]) == [32.0, 32.0]
    close(kept)
    @test isempty(open_ncfiles)
end

@testset "Shared readers of the same variable" begin
    FileReaders.close_all_ncfiles()
    PATH = joinpath(artifact"era5_example", "era5_t2m_sp_u10n_20210101.nc")
    open_ncfiles =
        Base.get_extension(ClimaUtilities, :ClimaUtilitiesNCDatasetsExt).NCFileReaderExt.OPEN_NCFILES
    NCDataset(PATH) do nc
        reader1 = FileReaders.NCFileReader(PATH, "sp")
        reader2 = FileReaders.NCFileReader(PATH, "sp")

        # The two readers share the same underlying dataset
        @test reader1.dataset === reader2.dataset

        # Closing the first reader must not close the file out from under the
        # second reader
        close(reader1)
        @test haskey(open_ncfiles, reader2.file_paths)
        @test FileReaders.read(reader2, DateTime(2021, 01, 01, 01)) ==
              nc["sp"][:, :, 2]

        # Check double close is a no-op
        close(reader1)
        @test haskey(open_ncfiles, reader2.file_paths)
        @test FileReaders.read(reader2, DateTime(2021, 01, 01, 01)) ==
              nc["sp"][:, :, 2]
        file_paths = reader2.file_paths
        close(reader2)
        @test !haskey(open_ncfiles, file_paths)

        # Check again that double close is an no-op
        close(reader2)
        @test !haskey(open_ncfiles, file_paths)

        # Check read from reader3 works after closing reader1 again
        reader3 = FileReaders.NCFileReader(PATH, "sp")
        close(reader1)
        @test haskey(open_ncfiles, file_paths)
        @test FileReaders.read(reader3, DateTime(2021, 01, 01, 01)) ==
              nc["sp"][:, :, 2]

        # Check same behavior if we close all NetCDF files instead of a specific
        # reader
        FileReaders.close_all_ncfiles()
        reader4 = FileReaders.NCFileReader(PATH, "sp")
        close(reader3)
        @test haskey(open_ncfiles, file_paths)
        close(reader4)
        @test !haskey(open_ncfiles, file_paths)
    end
end

@testset "NCFileReader without time" begin
    FileReaders.close_all_ncfiles()
    PATH = joinpath(
        artifact"era5_static_example",
        "era5_t2m_sp_u10n_20210101_static.nc",
    )
    NCDataset(PATH) do nc
        read_dates_func =
            Base.get_extension(ClimaUtilities, :ClimaUtilitiesNCDatasetsExt).NCFileReaderExt.read_available_dates

        available_dates = read_dates_func(nc)
        @test isempty(available_dates)

        ncreader = FileReaders.NCFileReader(PATH, "u10n")

        @test ncreader.dimensions[1] == nc["lon"][:]
        @test ncreader.dimensions[2] == nc["lat"][:]

        # This first read is a cache miss (using the DateTime(0) sentinel)
        first_read = FileReaders.read(ncreader)
        @test first_read == nc["u10n"][:, :]

        # Mutating a read should not corrupt the cache
        fill!(first_read, NaN)
        @test FileReaders.read(ncreader) == nc["u10n"][:, :]

        # Test read!
        dest = copy(nc["u10n"][:, :])
        fill!(dest, 0)
        FileReaders.read!(dest, ncreader)
        @test dest == nc["u10n"][:, :]

        @test isempty(FileReaders.available_dates(ncreader))

        FileReaders.close_all_ncfiles()
        open_ncfiles =
            Base.get_extension(ClimaUtilities, :ClimaUtilitiesNCDatasetsExt).NCFileReaderExt.OPEN_NCFILES
        @test isempty(open_ncfiles)
    end
end

@testset "NCFileReader with another time dimension" begin
    FileReaders.close_all_ncfiles()
    data_dir = mktempdir()
    times = [DateTime(2000, 1, 1), DateTime(2000, 1, 2)]
    # myvar is over valid_time, but the files also have a time dimension
    paths = map(eachindex(times)) do t
        path = joinpath(data_dir, "other_time_$t.nc")
        NCDataset(path, "c") do nc
            defVar(nc, "lon", [0.0, 1.0], ("lon",))
            defVar(nc, "time", [DateTime(1990, 1, t)], ("time",))
            defVar(nc, "valid_time", [times[t]], ("valid_time",))
            defVar(nc, "myvar", t * ones(2, 1), ("lon", "valid_time"))
        end
        return path
    end

    reader = FileReaders.NCFileReader(first(paths), "myvar")
    @test FileReaders.available_dates(reader) == times[1:1]
    close(reader)

    reader = FileReaders.NCFileReader(paths, "myvar")
    @test FileReaders.available_dates(reader) == times
    @test FileReaders.read(reader, times[2]) == [2.0, 2.0]
    close(reader)
end

@testset "NCFileReader with time_transform" begin
    FileReaders.close_all_ncfiles()
    data_dir = mktempdir()
    dates = [DateTime(2000, 1, 1), DateTime(2000, 1, 2), DateTime(2000, 1, 3)]
    function make_file(name, dates, data)
        path = joinpath(data_dir, name)
        NCDataset(path, "c") do nc
            defVar(nc, "lon", [0.0, 1.0], ("lon",))
            defVar(nc, "time", dates, ("time",))
            defVar(nc, "myvar", data, ("lon", "time"))
        end
        return path
    end
    # myvar is 1 at the first date, 2 at the second, and 3 at the third
    single_path =
        make_file("time_transform.nc", dates, [1.0 2.0 3.0; 1.0 2.0 3.0])
    time_transform = date -> date + Hour(5)

    reader = FileReaders.NCFileReader(single_path, "myvar")
    shifted = FileReaders.NCFileReader(single_path, "myvar"; time_transform)
    @test FileReaders.available_dates(shifted) == dates .+ Hour(5)
    for t in eachindex(dates)
        @test FileReaders.read(shifted, dates[t] + Hour(5)) == [t, t]
    end

    # A reader of the same variable without time_transform keeps the dates of
    # the file
    @test reader.dataset === shifted.dataset
    @test FileReaders.available_dates(reader) == dates
    for t in eachindex(dates)
        @test FileReaders.read(reader, dates[t]) == [t, t]
    end

    # The dates of the file are no longer available
    @test_throws "Problem with date" FileReaders.read(shifted, dates[2])
    close(reader)
    close(shifted)

    # Multiple files joined along the time dimension
    split_paths = [
        make_file("time_transform_$t.nc", dates[t:t], t * ones(2, 1)) for
        t in eachindex(dates)
    ]
    shifted = FileReaders.NCFileReader(split_paths, "myvar"; time_transform)
    @test FileReaders.available_dates(shifted) == dates .+ Hour(5)
    for t in eachindex(dates)
        @test FileReaders.read(shifted, dates[t] + Hour(5)) == [t, t]
    end
    close(shifted)

    # Without a time dimension, time_transform is not used
    static_path = joinpath(data_dir, "time_transform_static.nc")
    NCDataset(static_path, "c") do nc
        defVar(nc, "lon", [0.0, 1.0], ("lon",))
        defVar(nc, "myvar", [1.0, 2.0], ("lon",))
    end
    reader = FileReaders.NCFileReader(static_path, "myvar"; time_transform)
    @test isempty(FileReaders.available_dates(reader))
    @test FileReaders.read(reader) == [1.0, 2.0]
    close(reader)

    # The transformed dates have to be sorted. Here, the last date becomes the
    # first one
    @test_throws "not sorted in time" FileReaders.NCFileReader(
        single_path,
        "myvar";
        time_transform = date -> date == dates[3] ? dates[1] : date,
    )
    @test_throws "repeated dates" FileReaders.NCFileReader(
        single_path,
        "myvar";
        time_transform = date -> min(date, dates[2]),
    )
    open_ncfiles =
        Base.get_extension(ClimaUtilities, :ClimaUtilitiesNCDatasetsExt).NCFileReaderExt.OPEN_NCFILES
    @test isempty(open_ncfiles)
end

@testset "read_available_dates" begin
    read_dates_func =
        Base.get_extension(ClimaUtilities, :ClimaUtilitiesNCDatasetsExt).NCFileReaderExt.read_available_dates

    data_dir = mktempdir()
    NCDataset(joinpath(data_dir, "test_time_1.nc"), "c") do nc
        defDim(nc, "time", 2)
        times = [DateTime(2022), DateTime(2023)]
        defVar(nc, "time", times, ("time",))
        @test read_dates_func(nc) == times
    end
    NCDataset(joinpath(data_dir, "test_date_1.nc"), "c") do nc
        defDim(nc, "date", 2)
        times = [20220101, 20230101]
        defVar(nc, "date", times, ("date",))
        @test read_dates_func(nc) == DateTime.(string.(times), "yyyymmdd")
    end
    NCDataset(joinpath(data_dir, "test_valid_time_1.nc"), "c") do nc
        defDim(nc, "valid_time", 2)
        times = [DateTime(2022), DateTime(2023)]
        defVar(nc, "valid_time", times, ("valid_time",))
        @test read_dates_func(nc) == times
    end

    NCDataset(joinpath(@__DIR__, "test_data", "reinterpret_time_dim.nc")) do nc
        @test read_dates_func(nc) == Dates.DateTime.(
            [
                "1850-01-15T12:00:00"
                "1850-02-14T00:00:00"
                "1850-03-15T12:00:00"
                "1850-04-15T00:00:00"
            ],
        )
    end
end

@testset "read_missing_dims" begin
    FileReaders.close_all_ncfiles()
    PATH = joinpath(@__DIR__, "test_data", "missing_dim.nc")
    @test_throws contains(
        "missing_dim.nc\"] does not contain information about dimensions (\"missing_dim\",)",
    ) FileReaders.NCFileReader(PATH, "test_var")

    # A failed construction must not leak the open file in OPEN_NCFILES
    open_ncfiles =
        Base.get_extension(ClimaUtilities, :ClimaUtilitiesNCDatasetsExt).NCFileReaderExt.OPEN_NCFILES
    @test isempty(open_ncfiles)
end
