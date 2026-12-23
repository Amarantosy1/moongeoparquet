///|
fn is_valid_geometry_type_name(name : String) -> Bool {
  match name {
    "Point"
    | "LineString"
    | "Polygon"
    | "MultiPoint"
    | "MultiLineString"
    | "MultiPolygon"
    | "GeometryCollection"
    | "Point Z"
    | "LineString Z"
    | "Polygon Z"
    | "MultiPoint Z"
    | "MultiLineString Z"
    | "MultiPolygon Z"
    | "GeometryCollection Z" => true
    _ => false
  }
}

///|
fn validate_covering_path(
  col_name : String,
  axis : String,
  path : Array[String],
  out : Array[Diagnostic],
) -> Unit {
  if path.length() == 0 {
    out.push({
      severity: Error,
      code: "GPQ-E006",
      column: Some(col_name),
      message: "covering.bbox." + axis + " path must not be empty",
    })
  }
}

///|
/// Validate a GeoParquet 1.1 / 2.0 metadata model against specification rules.
pub fn validate(meta : GeoParquetMetadata) -> Array[Diagnostic] {
  let diagnostics : Array[Diagnostic] = []

  match meta.version {
    Unknown(raw) =>
      diagnostics.push({
        severity: Warning,
        code: "GPQ-W001",
        column: None,
        message: "Unrecognized GeoParquet version: " + raw,
      })
    _ => ()
  }

  if meta.primary_column.length() == 0 {
    diagnostics.push({
      severity: Error,
      code: "GPQ-E001",
      column: None,
      message: "primary_column must be a non-empty string",
    })
  }

  if meta.columns.length() == 0 {
    diagnostics.push({
      severity: Error,
      code: "GPQ-E002",
      column: None,
      message: "columns map must declare at least one geometry column",
    })
    return diagnostics
  }

  let mut primary_found = false
  for i = 0; i < meta.columns.length(); i = i + 1 {
    let col = meta.columns[i]
    if col.name == meta.primary_column {
      primary_found = true
    }

    // Validate geometry_types vocabulary
    for j = 0; j < col.geometry_types.length(); j = j + 1 {
      let gt = col.geometry_types[j]
      if not(is_valid_geometry_type_name(gt)) {
        diagnostics.push({
          severity: Error,
          code: "GPQ-E004",
          column: Some(col.name),
          message: "Invalid GeoParquet geometry_type value: " + gt,
        })
      }
    }

    // GeoParquet 2.0 requires Parquet native GEOMETRY/GEOGRAPHY logical types
    match meta.version {
      V2_0_0 =>
        if not(col.has_native_parquet_type) {
          diagnostics.push({
            severity: Error,
            code: "GPQ-E005",
            column: Some(col.name),
            message: "GeoParquet 2.0 column must use Parquet native GEOMETRY or GEOGRAPHY logical type",
          })
        }
      _ => ()
    }

    // Validate covering.bbox paths when declared
    match col.covering_bbox {
      Some(cov) => {
        validate_covering_path(col.name, "xmin", cov.xmin, diagnostics)
        validate_covering_path(col.name, "ymin", cov.ymin, diagnostics)
        validate_covering_path(col.name, "xmax", cov.xmax, diagnostics)
        validate_covering_path(col.name, "ymax", cov.ymax, diagnostics)
        match (cov.zmin, cov.zmax) {
          (Some(_), None) | (None, Some(_)) =>
            diagnostics.push({
              severity: Error,
              code: "GPQ-E007",
              column: Some(col.name),
              message: "covering.bbox zmin and zmax must either both be set or both be omitted",
            })
          (Some(zmin), Some(zmax)) => {
            validate_covering_path(col.name, "zmin", zmin, diagnostics)
            validate_covering_path(col.name, "zmax", zmax, diagnostics)
          }
          (None, None) => ()
        }
      }
      None =>
        // Recommend spatial pruning index when neither covering.bbox nor 2.0 GeospatialStatistics exist
        if not(col.has_geospatial_stats) {
          diagnostics.push({
            severity: Warning,
            code: "GPQ-W002",
            column: Some(col.name),
            message: "No covering.bbox or Parquet GeospatialStatistics found; row-group spatial pruning unavailable",
          })
        }
    }
  }

  if not(primary_found) && meta.primary_column.length() > 0 {
    diagnostics.push({
      severity: Error,
      code: "GPQ-E003",
      column: Some(meta.primary_column),
      message: "primary_column is not present in columns",
    })
  }

  diagnostics
}

///|
/// Return true when validation produced zero `Error`-level diagnostics.
pub fn is_valid(diagnostics : Array[Diagnostic]) -> Bool {
  for i = 0; i < diagnostics.length(); i = i + 1 {
    if diagnostics[i].severity == Error {
      return false
    }
  }
  true
}
