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

///|
test "checked JSON export roundtrips at v1 limits and refuses out-of-domain traces" {
  let frame : @moonbtor.Frame = {
    state: [0UL],
    inputs: [18446744073709551615UL],
  }
  let t : @moonbtor.Trace = {
    frames: Array::make(65, frame),
    bad_index: 10000,
  }
  let text = t.try_to_json_string().unwrap()
  assert_eq(text, t.to_json_string())
  assert_eq(@moonbtor.parse_trace(text).unwrap(), t)
  for property in [-1, 10001] {
    let invalid = { ..t, bad_index: property, }
    assert_true(invalid.try_to_json_string() is Err(_))
  }
  for count in [0, 66] {
    let invalid = { ..t, frames: Array::make(count, frame), }
    assert_true(invalid.try_to_json_string() is Err(_))
  }
  let large = { ..frame, inputs: Array::make(10000, 18446744073709551615UL), }
  let valid = { ..t, frames: [large], }
  assert_eq(
    @moonbtor.parse_trace(valid.try_to_json_string().unwrap()).unwrap(),
    valid,
  )
  let over = { ..t, frames: Array::make(5, large), }
  assert_true(over.try_to_json_string() is Err(_))
  let ports = { ..t, frames: [{ ..frame, state: Array::make(10001, 0UL), }], }
  assert_true(ports.try_to_json_string() is Err(_))
}
