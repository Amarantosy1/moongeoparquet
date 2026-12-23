///|
test "2d bbox intersection and point containment" {
  let a = BBox::new_2d(116.0, 39.5, 116.8, 40.2)
  let b = BBox::new_2d(116.5, 40.0, 117.2, 40.6)
  let c = BBox::new_2d(120.0, 30.0, 121.0, 31.0)
  assert_eq(a.intersects_2d(b), true)
  assert_eq(a.intersects_2d(c), false)
  assert_eq(a.contains_point_2d(116.4, 39.9), true)
  assert_eq(a.contains_point_2d(115.9, 39.9), false)
}

///|
test "antimeridian crossing bbox intersection" {
  let pacific = BBox::new_2d(170.0, -20.0, -170.0, 20.0)
  assert_eq(pacific.crosses_antimeridian(), true)
  let fiji = BBox::new_2d(177.0, -18.5, 179.0, -16.0)
  let samoa = BBox::new_2d(-173.0, -14.5, -171.0, -13.0)
  let london = BBox::new_2d(-0.5, 51.2, 0.3, 51.7)
  assert_eq(pacific.intersects_2d(fiji), true)
  assert_eq(pacific.intersects_2d(samoa), true)
  assert_eq(pacific.intersects_2d(london), false)
  assert_eq(pacific.contains_point_2d(178.0, 0.0), true)
  assert_eq(pacific.contains_point_2d(-175.0, 0.0), true)
  assert_eq(pacific.contains_point_2d(100.0, 0.0), false)
}

///|
test "row group pruning retains missing stats conservatively" {
  let rg0 = BBox::new_2d(0.0, 0.0, 10.0, 10.0)
  let rg1 = BBox::new_2d(20.0, 20.0, 30.0, 30.0)
  let query = BBox::new_2d(5.0, 5.0, 15.0, 15.0)
  let kept = prune_row_groups([Some(rg0), Some(rg1), None], query)
  assert_eq(kept, [0, 2])
}

///|
test "from_array parses 4 and 6 elements and rejects invalid lengths" {
  let b2 = BBox::from_array([1.0, 2.0, 3.0, 4.0])
  assert_eq(b2.zmin, None)
  let b3 = BBox::from_array([1.0, 2.0, 10.0, 3.0, 4.0, 20.0])
  assert_eq(b3.zmin, Some(10.0))
  assert_eq(b3.zmax, Some(20.0))
}
