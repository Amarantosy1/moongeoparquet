///|
test "audited reader verifies HTTP 206, ETag stability, and exact receipt reconciliation" {
  let payload = Bytes::make(1024, b'A')
  let mem = MemoryRangeReader::new(payload, etag=Some("\"abc\""))
  let audited = AuditedRangeReader::new(mem, max_total_bytes=Some(512L))
  let b1 = audited.fetch({ start: 0L, end: 128L, })
  let b2 = audited.fetch({ start: 512L, end: 640L, })
  assert_eq(b1.length(), 128)
  assert_eq(b2.length(), 128)
  let r = audited.receipt(2, 256L, true)
  assert_eq(r.complete_result, true)
  assert_eq(r.bytes_delta_from_plan, 0L)
  assert_eq(r.etag_consistent, true)
  assert_eq(r.protocol_violations.length(), 0)
}

///|
test "audited reader rejects HTTP 200 full-file fallback when server ignores Range" {
  let payload = Bytes::make(2048, b'B')
  let mem = MemoryRangeReader::new(payload, fault=IgnoreRangeReturn200)
  let audited = AuditedRangeReader::new(mem, max_total_bytes=Some(512L))
  let failed = try {
    let _ = audited.fetch({ start: 100L, end: 200L, })
    false
  } catch {
    RangeIgnoredByServer(200, 2048L) => true
    _ => false
  }
  assert_eq(failed, true)
  let r = audited.receipt(1, 100L, false)
  assert_eq(r.complete_result, false)
  assert_eq(r.bytes_delta_from_plan, 1948L)
  assert_eq(r.protocol_violations.length(), 1)
}

///|
test "audited reader detects mid-query ETag drift and truncated responses" {
  let payload = Bytes::make(1024, b'C')
  let drift_mem = MemoryRangeReader::new(
    payload,
    etag=Some("\"v1\""),
    fault=DriftETagOnRequest(2, "\"v2\""),
  )
  let audited = AuditedRangeReader::new(drift_mem)
  let _ = audited.fetch({ start: 0L, end: 64L, })
  let drifted = try {
    let _ = audited.fetch({ start: 64L, end: 128L, })
    false
  } catch {
    ETagMismatch("\"v1\"", "\"v2\"") => true
    _ => false
  }
  assert_eq(drifted, true)
  assert_eq(audited.receipt(2, 128L, false).complete_result, false)

  let trunc_mem = MemoryRangeReader::new(payload, fault=TruncateResponseBy(10))
  let trunc_audited = AuditedRangeReader::new(trunc_mem)
  let truncated = try {
    let _ = trunc_audited.fetch({ start: 0L, end: 64L, })
    false
  } catch {
    ResponseLengthMismatch(64L, 54L) => true
    _ => false
  }
  assert_eq(truncated, true)
}
