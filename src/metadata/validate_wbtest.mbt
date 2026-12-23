///|
test "valid geoparquet 2.0 native column passes with zero diagnostics" {
  let col : ColumnMetadata = {
    name: "geometry",
    encoding: ParquetNativeGeometry,
    geometry_types: ["Polygon", "MultiPolygon"],
    edges: Planar,
    orientation: Some(Counterclockwise),
    bbox: None,
    covering_bbox: None,
    has_native_parquet_type: true,
    has_geospatial_stats: true,
  }
  let meta : GeoParquetMetadata = {
    version: V2_0_0,
    primary_column: "geometry",
    columns: [col],
  }
  let diags = validate(meta)
  assert_eq(is_valid(diags), true)
  assert_eq(diags.length(), 0)
}

///|
test "geoparquet 2.0 without native parquet logical type fails GPQ-E005" {
  let col : ColumnMetadata = {
    name: "geometry",
    encoding: Wkb,
    geometry_types: ["Point"],
    edges: Planar,
    orientation: None,
    bbox: None,
    covering_bbox: None,
    has_native_parquet_type: false,
    has_geospatial_stats: true,
  }
  let meta : GeoParquetMetadata = {
    version: V2_0_0,
    primary_column: "geometry",
    columns: [col],
  }
  let diags = validate(meta)
  assert_eq(is_valid(diags), false)
  assert_eq(diags[0].code, "GPQ-E005")
}

///|
test "missing primary column and invalid geometry type are reported" {
  let col : ColumnMetadata = {
    name: "geom",
    encoding: Wkb,
    geometry_types: ["InvalidShape"],
    edges: Spherical,
    orientation: None,
    bbox: None,
    covering_bbox: Some({
      xmin: ["bbox", "xmin"],
      ymin: ["bbox", "ymin"],
      xmax: ["bbox", "xmax"],
      ymax: ["bbox", "ymax"],
      zmin: Some(["bbox", "zmin"]),
      zmax: None,
    }),
    has_native_parquet_type: false,
    has_geospatial_stats: false,
  }
  let meta : GeoParquetMetadata = {
    version: V1_1_0,
    primary_column: "geometry",
    columns: [col],
  }
  let diags = validate(meta)
  assert_eq(is_valid(diags), false)
  assert_eq(diags.length(), 3)
}
