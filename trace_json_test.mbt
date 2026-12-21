///|
fn trace_document(version : String, property : String) -> String {
  "{\"version\":\{version},\"bad_index\":\{property},\"frames\":[{\"state\":[],\"inputs\":[]}]}"
}

///|
test "trace schema version must be exactly one before rounding" {
  for
    version in [
      "1.00000000000000001", "0.99999999999999999", "10.0000000000000001e-1",
    ] {
    assert_true(
      @moonbtor.parse_trace(trace_document(version, "0")) is Err(_),
      msg=version,
    )
  }
}

///|
test "trace property ordinal must be exactly integral before rounding" {
  for
    ordinal in [
      "1.00000000000000001", "9999.99999999999999", "1e-400", "-1e-400", "9.9999999999999999E-1",
    ] {
    assert_true(
      @moonbtor.parse_trace(trace_document("1", ordinal)) is Err(_),
      msg=ordinal,
    )
  }
}

///|
test "trace metadata accepts exact equivalent decimal and exponent forms" {
  for
    (text, expected) in [
      ("0", 0),
      ("-0.0", 0),
      ("10.00e-1", 1),
      ("0.012E+3", 12),
      ("10000.000", 10000),
    ] {
    let result = @moonbtor.parse_trace(trace_document("1.0e0", text)).unwrap()
    assert_eq(result.bad_index, expected)
  }
  assert_true(@moonbtor.parse_trace(trace_document("1", "10001")) is Err(_))
  assert_true(
    @moonbtor.parse_trace(trace_document("1", "[[[[[[[[[0]]]]]]]]]")) is Err(_),
  )
}

///|
test "versioned trace JSON roundtrips and rejects corrupt schema" {
  let t : @moonbtor.Trace = {
    frames: [{ state: [4294967295UL], inputs: [0UL], }],
    bad_index: 2,
  }
  assert_eq(@moonbtor.parse_trace(t.to_json_string()).unwrap(), t)
  for
    bad in [
      "{}", "{\"version\":1,\"bad_index\":0,\"frames\":[]}", "{\"version\":1,\"version\":1,\"bad_index\":0,\"frames\":[{\"state\":[],\"inputs\":[]}]}",
      "{\"version\":1,\"bad_index\":0.5,\"frames\":[{}]}",
    ] {
    assert_true(@moonbtor.parse_trace(bad) is Err(_))
  }
}
