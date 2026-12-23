///|
/// Errors raised when constructing or validating bounding boxes.
#derive(Debug, Eq)
pub suberror BBoxError {
  NonFiniteCoordinate(String)
  InvertedYRange(Double, Double)
  InvertedZRange(Double, Double)
  InvalidArrayLength(Int32)
}

///|
/// Axis-aligned 2D or 3D bounding box following GeoParquet 1.1 / 2.0 semantics.
///
/// Note: `xmin > xmax` is permitted for geographic coordinates crossing the
/// antimeridian (180/-180 longitude), whereas `ymin > ymax` and `zmin > zmax`
/// are rejected.
#derive(Debug, Eq)
pub(all) struct BBox {
  xmin : Double
  ymin : Double
  xmax : Double
  ymax : Double
  zmin : Double?
  zmax : Double?
}

///|
fn is_finite(v : Double) -> Bool {
  not(v.is_nan()) && not(v.is_inf())
}

///|
/// Create a validated 2D bounding box.
pub fn BBox::new_2d(
  xmin : Double,
  ymin : Double,
  xmax : Double,
  ymax : Double,
) -> BBox raise BBoxError {
  if not(is_finite(xmin)) {
    raise NonFiniteCoordinate("xmin")
  }
  if not(is_finite(ymin)) {
    raise NonFiniteCoordinate("ymin")
  }
  if not(is_finite(xmax)) {
    raise NonFiniteCoordinate("xmax")
  }
  if not(is_finite(ymax)) {
    raise NonFiniteCoordinate("ymax")
  }
  if ymin > ymax {
    raise InvertedYRange(ymin, ymax)
  }
  { xmin, ymin, xmax, ymax, zmin: None, zmax: None, }
}

///|
/// Create a validated 3D bounding box.
pub fn BBox::new_3d(
  xmin : Double,
  ymin : Double,
  zmin : Double,
  xmax : Double,
  ymax : Double,
  zmax : Double,
) -> BBox raise BBoxError {
  let base = BBox::new_2d(xmin, ymin, xmax, ymax)
  if not(is_finite(zmin)) {
    raise NonFiniteCoordinate("zmin")
  }
  if not(is_finite(zmax)) {
    raise NonFiniteCoordinate("zmax")
  }
  if zmin > zmax {
    raise InvertedZRange(zmin, zmax)
  }
  { ..base, zmin: Some(zmin), zmax: Some(zmax), }
}

///|
/// Parse a GeoParquet 4-element `[xmin, ymin, xmax, ymax]` or
/// 6-element `[xmin, ymin, zmin, xmax, ymax, zmax]` coordinate array.
pub fn BBox::from_array(values : Array[Double]) -> BBox raise BBoxError {
  match values.length() {
    4 => BBox::new_2d(values[0], values[1], values[2], values[3])
    6 =>
      BBox::new_3d(
        values[0],
        values[1],
        values[2],
        values[3],
        values[4],
        values[5],
      )
    n => raise InvalidArrayLength(n)
  }
}

///|
/// Returns true if the bounding box wraps across the antimeridian (`xmin > xmax`).
pub fn BBox::crosses_antimeridian(self : BBox) -> Bool {
  self.xmin > self.xmax
}

///|
/// Check 2D intersection between two bounding boxes, conservatively handling
/// antimeridian-wrapping envelopes.
pub fn BBox::intersects_2d(self : BBox, other : BBox) -> Bool {
  if self.ymax < other.ymin || other.ymax < self.ymin {
    return false
  }
  match (self.crosses_antimeridian(), other.crosses_antimeridian()) {
    (false, false) => not(self.xmax < other.xmin || other.xmax < self.xmin)
    (true, true) => true
    (true, false) => other.xmax >= self.xmin || other.xmin <= self.xmax
    (false, true) => self.xmax >= other.xmin || self.xmin <= other.xmax
  }
}

///|
/// Check whether a 2D point `(x, y)` lies within or on the boundary of this box.
pub fn BBox::contains_point_2d(self : BBox, x : Double, y : Double) -> Bool {
  if not(is_finite(x)) || not(is_finite(y)) {
    return false
  }
  if y < self.ymin || y > self.ymax {
    return false
  }
  if self.crosses_antimeridian() {
    x >= self.xmin || x <= self.xmax
  } else {
    x >= self.xmin && x <= self.xmax
  }
}

///|
/// Return indices of row groups whose bounding boxes intersect the query box.
/// Row groups without statistics (`None`) are conservatively retained.
pub fn prune_row_groups(
  row_group_bboxes : Array[BBox?],
  query : BBox,
) -> Array[Int32] {
  let kept : Array[Int32] = []
  for i = 0; i < row_group_bboxes.length(); i = i + 1 {
    match row_group_bboxes[i] {
      None => kept.push(i)
      Some(rg_box) => if rg_box.intersects_2d(query) { kept.push(i) }
    }
  }
  kept
}
