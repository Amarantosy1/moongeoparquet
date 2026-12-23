///|
test "footer probe clamps small files and formats RFC 9110 header" {
  let small = plan_footer_probe(4096L, 65536L)
  assert_eq(small.start, 0L)
  assert_eq(small.end, 4096L)
  assert_eq(small.to_http_range_header(), "bytes=0-4095")

  let large = plan_footer_probe(1000000L, 65536L)
  assert_eq(large.start, 934464L)
  assert_eq(large.len(), 65536L)
}

///|
test "coalesce_spans merges nearby chunks and splits distant chunks" {
  let opts : CoalesceOptions = { max_gap_bytes: 100L, max_range_bytes: 2000L, }
  let input : Array[ByteSpan] = [
    { start: 1000L, end: 1200L, },
    { start: 100L, end: 300L, },
    { start: 350L, end: 500L, },
    { start: 1250L, end: 1500L, },
  ]
  let out = coalesce_spans(input, opts)
  assert_eq(out.length(), 2)
  assert_eq(out[0], { start: 100L, end: 500L, })
  assert_eq(out[1], { start: 1000L, end: 1500L, })
}

///|
test "coalesce_spans respects max_range_bytes cap" {
  let opts : CoalesceOptions = { max_gap_bytes: 100L, max_range_bytes: 500L, }
  let input : Array[ByteSpan] = [
    { start: 0L, end: 300L, },
    { start: 310L, end: 600L, },
  ]
  let out = coalesce_spans(input, opts)
  assert_eq(out.length(), 2)
  assert_eq(out[0], { start: 0L, end: 300L, })
  assert_eq(out[1], { start: 310L, end: 600L, })
}
