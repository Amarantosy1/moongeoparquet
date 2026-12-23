///|
/// Supported GeoParquet specification versions.
#derive(Debug, Eq)
pub(all) enum SpecVersion {
  V1_0_0
  V1_1_0
  V2_0_0
  Unknown(String)
}

///|
/// Geometry column encoding per GeoParquet 1.1.0 & 2.0.0.
#derive(Debug, Eq)
pub(all) enum GeometryEncoding {
  Wkb
  Point
  LineString
  Polygon
  MultiPoint
  MultiLineString
  MultiPolygon
  ParquetNativeGeometry
  ParquetNativeGeography
}

///|
/// Edge interpretation semantics.
#derive(Debug, Eq)
pub(all) enum Edges {
  Planar
  Spherical
}

///|
/// Polygon ring winding orientation.
#derive(Debug, Eq)
pub(all) enum Orientation {
  Counterclockwise
}

///|
/// GeoParquet 1.1.0 `covering.bbox` column path descriptors.
#derive(Debug, Eq)
pub(all) struct CoveringBBox {
  xmin : Array[String]
  ymin : Array[String]
  xmax : Array[String]
  ymax : Array[String]
  zmin : Array[String]?
  zmax : Array[String]?
}

///|
/// Metadata describing a single geospatial column in GeoParquet 1.1 / 2.0.
#derive(Debug, Eq)
pub(all) struct ColumnMetadata {
  name : String
  encoding : GeometryEncoding
  geometry_types : Array[String]
  edges : Edges
  orientation : Orientation?
  bbox : @bbox.BBox?
  covering_bbox : CoveringBBox?
  has_native_parquet_type : Bool
  has_geospatial_stats : Bool
}

///|
/// Top-level GeoParquet file metadata model unifying 1.1 `geo` metadata and
/// 2.0 Parquet native `GEOMETRY`/`GEOGRAPHY` columns.
#derive(Debug, Eq)
pub(all) struct GeoParquetMetadata {
  version : SpecVersion
  primary_column : String
  columns : Array[ColumnMetadata]
}

///|
/// Structured compliance finding emitted by the validator.
#derive(Debug, Eq)
pub(all) enum Severity {
  Error
  Warning
}

///|
/// Individual diagnostic entry with a stable rule code.
#derive(Debug, Eq)
pub(all) struct Diagnostic {
  severity : Severity
  code : String
  column : String?
  message : String
}
