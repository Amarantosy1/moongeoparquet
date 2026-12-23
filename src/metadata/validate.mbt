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
    | "GeometryCollection Z"
    | "Point M"
    | "LineString M"
    | "Polygon M"
    | "MultiPoint M"
    | "MultiLineString M"
    | "MultiPolygon M"
    | "GeometryCollection M"
    | "Point ZM"
    | "LineString ZM"
    | "Polygon ZM"
    | "MultiPoint ZM"
    | "MultiLineString ZM"
    | "MultiPolygon ZM"
    | "GeometryCollection ZM" => true
    _ => false
  }
}

///|
/// Check whether an ISO WKB integer geometry type code is valid per Parquet `Geospatial.md`.
pub fn is_valid_wkb_type_code(code : Int32) -> Bool {
  let base = code % 1000
  let dim = code / 1000
  base >= 1 && base <= 7 && dim >= 0 && dim <= 3
}

///|
fn validate_covering_axis_path(
  col_name : String,
  expected_axis : String,
  path : Array[String],
  expected_root : String?,
  out : Array[Diagnostic],
) -> String? {
  if path.length() != 2 {
    out.push({
      kind: SpecViolation,
      code: "GPQ-E006",
      column: Some(col_name),
      message: "covering.bbox." +
      expected_axis +
      " must be a 2-element root path [col_name, \"" +
      expected_axis +
      "\"]",
    })
    return expected_root
  }
  let root_col = path[0]
  let leaf = path[1]
  if root_col.length() == 0 {
    out.push({
      kind: SpecViolation,
      code: "GPQ-E006",
      column: Some(col_name),
      message: "covering.bbox." +
      expected_axis +
      " root column name must not be empty",
    })
  }
  if leaf != expected_axis {
    out.push({
      kind: SpecViolation,
      code: "GPQ-E008",
      column: Some(col_name),
      message: "covering.bbox." +
      expected_axis +
      " second element must equal \"" +
      expected_axis +
      "\", got \"" +
      leaf +
      "\"",
    })
  }
  match expected_root {
    None => Some(root_col)
    Some(prev) => {
      if prev != root_col {
        out.push({
          kind: SpecViolation,
          code: "GPQ-E009",
          column: Some(col_name),
          message: "covering.bbox paths must share one root struct column (\"" +
          prev +
          "\" vs \"" +
          root_col +
          "\")",
        })
      }
      Some(prev)
    }
  }
}

///|
fn has_duplicate_string(items : Array[String]) -> String? {
  for i = 0; i < items.length(); i = i + 1 {
    for j = i + 1; j < items.length(); j = j + 1 {
      if items[i] == items[j] {
        return Some(items[i])
      }
    }
  }
  None
}

///|
/// Validate a GeoParquet 1.1 / 2.0 metadata model with 4-tier diagnostics:
/// `SpecViolation`, `PerfAdvice`, `Unsupported`, and `Indeterminate`.
pub fn validate(meta : GeoParquetMetadata) -> Array[Diagnostic] {
  let diagnostics : Array[Diagnostic] = []

  match meta.version {
    Unknown(raw) =>
      diagnostics.push({
        kind: Unsupported,
        code: "GPQ-U001",
        column: None,
        message: "Unrecognized GeoParquet version: " + raw,
      })
    _ => ()
  }

  if meta.primary_column.length() == 0 {
    diagnostics.push({
      kind: SpecViolation,
      code: "GPQ-E001",
      column: None,
      message: "primary_column must be a non-empty string",
    })
  }

  if meta.columns.length() == 0 {
    diagnostics.push({
      kind: SpecViolation,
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

    match col.encoding {
      UnknownEncoding(raw) =>
        diagnostics.push({
          kind: SpecViolation,
          code: "GPQ-E010",
          column: Some(col.name),
          message: "Invalid or missing GeoParquet encoding: " + raw,
        })
      Point
      | LineString
      | Polygon
      | MultiPoint
      | MultiLineString
      | MultiPolygon =>
        diagnostics.push({
          kind: Unsupported,
          code: "GPQ-U002",
          column: Some(col.name),
          message: "GeoArrow native geometry column decoding is not supported in v0.1 (only WKB / Parquet native GEOMETRY & GEOGRAPHY)",
        })
      _ => ()
    }

    match col.edges {
      UnknownEdges(raw) =>
        diagnostics.push({
          kind: SpecViolation,
          code: "GPQ-E011",
          column: Some(col.name),
          message: "Invalid edges value: " + raw,
        })
      Spherical =>
        match col.orientation {
          Some(Counterclockwise) => ()
          _ =>
            diagnostics.push({
              kind: PerfAdvice,
              code: "GPQ-P001",
              column: Some(col.name),
              message: "Spherical edges without orientation=\"counterclockwise\" may cause ambiguous polygon winding interpretation",
            })
        }
      Planar => ()
    }

    match col.orientation {
      Some(UnknownOrientation(raw)) =>
        diagnostics.push({
          kind: SpecViolation,
          code: "GPQ-E012",
          column: Some(col.name),
          message: "Invalid orientation value: " + raw,
        })
      _ => ()
    }

    for j = 0; j < col.geometry_types.length(); j = j + 1 {
      let gt = col.geometry_types[j]
      if not(is_valid_geometry_type_name(gt)) {
        diagnostics.push({
          kind: SpecViolation,
          code: "GPQ-E004",
          column: Some(col.name),
          message: "Invalid GeoParquet geometry_type value: " + gt,
        })
      }
    }
    match has_duplicate_string(col.geometry_types) {
      Some(dup) =>
        diagnostics.push({
          kind: SpecViolation,
          code: "GPQ-E013",
          column: Some(col.name),
          message: "Duplicate geometry_type entry: " + dup,
        })
      None => ()
    }

    match meta.version {
      V2_0_0 =>
        if not(col.has_native_parquet_type) {
          if meta.schema_verified {
            diagnostics.push({
              kind: SpecViolation,
              code: "GPQ-E005",
              column: Some(col.name),
              message: "GeoParquet 2.0 column must use Parquet native GEOMETRY or GEOGRAPHY logical type",
            })
          } else {
            diagnostics.push({
              kind: Indeterminate,
              code: "GPQ-I001",
              column: Some(col.name),
              message: "Cannot verify GeoParquet 2.0 native GEOMETRY/GEOGRAPHY logical type without Parquet Thrift schema",
            })
          }
        }
      _ => ()
    }

    match col.covering_bbox {
      Some(cov) => {
        let r1 = validate_covering_axis_path(
          col.name,
          "xmin",
          cov.xmin,
          None,
          diagnostics,
        )
        let r2 = validate_covering_axis_path(
          col.name,
          "ymin",
          cov.ymin,
          r1,
          diagnostics,
        )
        let r3 = validate_covering_axis_path(
          col.name,
          "xmax",
          cov.xmax,
          r2,
          diagnostics,
        )
        let r4 = validate_covering_axis_path(
          col.name,
          "ymax",
          cov.ymax,
          r3,
          diagnostics,
        )
        match (cov.zmin, cov.zmax) {
          (Some(_), None) | (None, Some(_)) =>
            diagnostics.push({
              kind: SpecViolation,
              code: "GPQ-E007",
              column: Some(col.name),
              message: "covering.bbox zmin and zmax must either both be set or both be omitted",
            })
          (Some(zmin), Some(zmax)) => {
            let r5 = validate_covering_axis_path(
              col.name,
              "zmin",
              zmin,
              r4,
              diagnostics,
            )
            let _ = validate_covering_axis_path(
              col.name,
              "zmax",
              zmax,
              r5,
              diagnostics,
            )
          }
          (None, None) => ()
        }
        if not(meta.schema_verified) {
          diagnostics.push({
            kind: Indeterminate,
            code: "GPQ-I002",
            column: Some(col.name),
            message: "covering.bbox physical FLOAT/DOUBLE type and root-level schema placement require Parquet schema cross-check",
          })
        }
      }
      None =>
        if not(col.has_geospatial_stats) {
          diagnostics.push({
            kind: PerfAdvice,
            code: "GPQ-P002",
            column: Some(col.name),
            message: "No covering.bbox or Parquet GeospatialStatistics found; row-group spatial pruning unavailable",
          })
        }
    }
  }

  if not(primary_found) && meta.primary_column.length() > 0 {
    diagnostics.push({
      kind: SpecViolation,
      code: "GPQ-E003",
      column: Some(meta.primary_column),
      message: "primary_column is not present in columns",
    })
  }

  diagnostics
}

///|
/// Return true when validation produced zero `SpecViolation` diagnostics.
pub fn has_no_spec_violations(diagnostics : Array[Diagnostic]) -> Bool {
  for i = 0; i < diagnostics.length(); i = i + 1 {
    if diagnostics[i].kind == SpecViolation {
      return false
    }
  }
  true
}
