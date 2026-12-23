///|
/// Errors raised by runtime byte-range readers or protocol reconciliation checks.
#derive(Debug, Eq)
pub suberror IoError {
  OutOfBounds(Int64, Int64, Int64)
  RangeIgnoredByServer(Int32, Int64)
  HttpStatusViolation(Int32)
  ETagMismatch(String, String)
  ContentRangeTotalMismatch(Int64, Int64)
  ResponseLengthMismatch(Int64, Int64)
  RuntimeBudgetExceeded(Int64, Int64)
  BackendError(String)
}

///|
pub fn IoError::to_string(self : IoError) -> String {
  match self {
    OutOfBounds(s, e, total) =>
      "OutOfBounds(" +
      s.to_string() +
      ", " +
      e.to_string() +
      ", " +
      total.to_string() +
      ")"
    RangeIgnoredByServer(code, bytes) =>
      "RangeIgnoredByServer(" +
      code.to_string() +
      ", " +
      bytes.to_string() +
      ")"
    HttpStatusViolation(code) => "HttpStatusViolation(" + code.to_string() + ")"
    ETagMismatch(a, b) => "ETagMismatch(" + a + ", " + b + ")"
    ContentRangeTotalMismatch(a, b) =>
      "ContentRangeTotalMismatch(" + a.to_string() + ", " + b.to_string() + ")"
    ResponseLengthMismatch(exp, got) =>
      "ResponseLengthMismatch(" + exp.to_string() + ", " + got.to_string() + ")"
    RuntimeBudgetExceeded(got, cap) =>
      "RuntimeBudgetExceeded(" + got.to_string() + ", " + cap.to_string() + ")"
    BackendError(msg) => "BackendError(" + msg + ")"
  }
}

///|
/// Response returned for a single byte-range fetch.
#derive(Debug, Eq)
pub(all) struct RangeResponse {
  span : @range.ByteSpan
  bytes : Bytes
  http_status : Int32?
  content_range_total : Int64?
  etag : String?
}

///|
/// Runtime-agnostic random-access byte-range reader implemented by thin Native,
/// JS, or Browser Wasm-GC adapters.
pub(open) trait ByteRangeReader {
  fn total_size(Self) -> Int64?
  fn read_range(Self, @range.ByteSpan) -> RangeResponse raise IoError
}

///|
/// Post-execution reconciliation receipt comparing planned vs actual I/O.
#derive(Debug, Eq)
pub(all) struct ExecutionReceipt {
  planned_requests : Int32
  actual_requests : Int32
  planned_bytes : Int64
  actual_bytes_received : Int64
  bytes_delta_from_plan : Int64
  etag : String?
  etag_consistent : Bool
  protocol_violations : Array[String]
  /// Strictly false whenever any budget violation, protocol error, or truncation occurred.
  complete_result : Bool
}

///|
/// Fault-injection modes for deterministic testing of HTTP Range edge cases.
#derive(Debug, Eq)
pub(all) enum MockFaultMode {
  NormalHttp206
  IgnoreRangeReturn200
  DriftETagOnRequest(Int32, String)
  TruncateResponseBy(Int32)
}

///|
/// In-memory random-access reader with optional HTTP fault injection.
pub struct MemoryRangeReader {
  data : Bytes
  initial_etag : String?
  fault : MockFaultMode
  mut request_seq : Int32
}

///|
pub fn MemoryRangeReader::new(
  data : Bytes,
  etag~ : String? = Some("\"v1\""),
  fault~ : MockFaultMode = NormalHttp206,
) -> MemoryRangeReader {
  { data, initial_etag: etag, fault, request_seq: 0, }
}

///|
pub impl ByteRangeReader for MemoryRangeReader with fn total_size(self) {
  Some(self.data.length().to_int64())
}

///|
pub impl ByteRangeReader for MemoryRangeReader with fn read_range(self, span) {
  let total = self.data.length().to_int64()
  if span.start < 0L || span.end <= span.start || span.end > total {
    raise OutOfBounds(span.start, span.end, total)
  }
  self.request_seq = self.request_seq + 1
  match self.fault {
    IgnoreRangeReturn200 =>
      {
        span,
        bytes: self.data,
        http_status: Some(200),
        content_range_total: None,
        etag: self.initial_etag,
      }
    DriftETagOnRequest(target_seq, drifted) => {
      let slice = self.data[span.start.to_int():span.end.to_int()].to_owned()
      let tag = if self.request_seq >= target_seq {
        Some(drifted)
      } else {
        self.initial_etag
      }
      {
        span,
        bytes: slice,
        http_status: Some(206),
        content_range_total: Some(total),
        etag: tag,
      }
    }
    TruncateResponseBy(drop_bytes) => {
      let req_len = (span.end - span.start).to_int()
      let actual_len = if req_len > drop_bytes {
        req_len - drop_bytes
      } else {
        0
      }
      let slice = self.data[span.start.to_int():span.start.to_int() + actual_len].to_owned()
      {
        span,
        bytes: slice,
        http_status: Some(206),
        content_range_total: Some(total),
        etag: self.initial_etag,
      }
    }
    NormalHttp206 => {
      let slice = self.data[span.start.to_int():span.end.to_int()].to_owned()
      {
        span,
        bytes: slice,
        http_status: Some(206),
        content_range_total: Some(total),
        etag: self.initial_etag,
      }
    }
  }
}

///|
/// Audited wrapper around any `ByteRangeReader` that enforces hard runtime
/// byte budgets, HTTP 206 / Content-Range / ETag consistency, and produces
/// a verifiable `ExecutionReceipt`.
pub struct AuditedRangeReader[R] {
  inner : R
  max_total_bytes : Int64?
  mut observed_total_size : Int64?
  mut observed_etag : String?
  mut etag_consistent : Bool
  mut actual_requests : Int32
  mut actual_bytes_received : Int64
  protocol_violations : Array[String]
}

///|
pub fn[R : ByteRangeReader] AuditedRangeReader::new(
  inner : R,
  max_total_bytes~ : Int64? = None,
) -> AuditedRangeReader[R] {
  let size = inner.total_size()
  {
    inner,
    max_total_bytes,
    observed_total_size: size,
    observed_etag: None,
    etag_consistent: true,
    actual_requests: 0,
    actual_bytes_received: 0L,
    protocol_violations: [],
  }
}

///|
pub fn[R : ByteRangeReader] AuditedRangeReader::total_size(
  self : AuditedRangeReader[R],
) -> Int64? {
  match self.observed_total_size {
    Some(s) => Some(s)
    None => self.inner.total_size()
  }
}

///|
/// Perform a single audited byte-range fetch with strict protocol and budget verification.
pub fn[R : ByteRangeReader] AuditedRangeReader::fetch(
  self : AuditedRangeReader[R],
  span : @range.ByteSpan,
) -> Bytes raise IoError {
  let expected_len = span.len()
  match self.max_total_bytes {
    Some(cap) =>
      if self.actual_bytes_received + expected_len > cap {
        self.protocol_violations.push(
          "pre-fetch budget exceeded: requested " +
          (self.actual_bytes_received + expected_len).to_string() +
          " > cap " +
          cap.to_string(),
        )
        raise RuntimeBudgetExceeded(
          self.actual_bytes_received + expected_len,
          cap,
        )
      }
    None => ()
  }

  let resp = self.inner.read_range(span)
  let got_len = resp.bytes.length().to_int64()
  self.actual_requests = self.actual_requests + 1
  self.actual_bytes_received = self.actual_bytes_received + got_len

  // Verify HTTP status when present (strictly reject silent 200 full-file responses)
  match resp.http_status {
    Some(206) => ()
    Some(200) => {
      let full_file_ok = match self.observed_total_size {
        Some(total) => span.start == 0L && span.end == total
        None => false
      }
      if !full_file_ok {
        self.protocol_violations.push(
          "server ignored Range header and returned HTTP 200 (" +
          got_len.to_string() +
          " bytes)",
        )
        raise RangeIgnoredByServer(200, got_len)
      }
    }
    Some(code) => {
      self.protocol_violations.push(
        "unexpected HTTP status: " + code.to_string(),
      )
      raise HttpStatusViolation(code)
    }
    None => ()
  }

  // Verify post-fetch runtime budget (guards against oversized responses)
  match self.max_total_bytes {
    Some(cap) =>
      if self.actual_bytes_received > cap {
        self.protocol_violations.push(
          "post-fetch budget exceeded: received " +
          self.actual_bytes_received.to_string() +
          " > cap " +
          cap.to_string(),
        )
        raise RuntimeBudgetExceeded(self.actual_bytes_received, cap)
      }
    None => ()
  }

  // Verify Content-Range total size stability
  match resp.content_range_total {
    Some(reported_total) =>
      match self.observed_total_size {
        None => self.observed_total_size = Some(reported_total)
        Some(prev_total) =>
          if prev_total != reported_total {
            self.protocol_violations.push(
              "Content-Range total size changed from " +
              prev_total.to_string() +
              " to " +
              reported_total.to_string(),
            )
            raise ContentRangeTotalMismatch(prev_total, reported_total)
          }
      }
    None => ()
  }

  // Verify ETag stability across requests
  match resp.etag {
    Some(tag) =>
      match self.observed_etag {
        None => self.observed_etag = Some(tag)
        Some(prev) =>
          if prev != tag {
            self.etag_consistent = false
            self.protocol_violations.push(
              "ETag drifted mid-query from " + prev + " to " + tag,
            )
            raise ETagMismatch(prev, tag)
          }
      }
    None => ()
  }

  // Verify exact byte length
  if got_len != expected_len {
    self.protocol_violations.push(
      "response length mismatch: expected " +
      expected_len.to_string() +
      ", got " +
      got_len.to_string(),
    )
    raise ResponseLengthMismatch(expected_len, got_len)
  }

  resp.bytes
}

///|
/// Emit a post-execution reconciliation receipt against the planned request/byte counts.
pub fn[R] AuditedRangeReader::receipt(
  self : AuditedRangeReader[R],
  planned_requests : Int32,
  planned_bytes : Int64,
  completed_cleanly : Bool,
) -> ExecutionReceipt {
  let ok = completed_cleanly &&
    self.etag_consistent &&
    self.protocol_violations.length() == 0
  {
    planned_requests,
    actual_requests: self.actual_requests,
    planned_bytes,
    actual_bytes_received: self.actual_bytes_received,
    bytes_delta_from_plan: self.actual_bytes_received - planned_bytes,
    etag: self.observed_etag,
    etag_consistent: self.etag_consistent,
    protocol_violations: self.protocol_violations,
    complete_result: ok,
  }
}
