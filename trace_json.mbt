///|
/// Export a trace only if it fits the same schema and resource limits as parse_trace.
/// Model-specific constraints and port shapes still require Model::replay.
pub fn Trace::try_to_json_string(self : Trace) -> Result[String, Diagnostic] {
  try {
    if self.bad_index < 0 || self.bad_index > 10000 {
      fail(0, "trace integer out of range")
    }
    if self.frames.is_empty() || self.frames.length() > 65 {
      fail(0, "trace must have one to 65 frames")
    }
    // Count the quoted values before building the JSON tree. The final
    // string check also includes the field names, brackets and separators.
    let mut remaining = 1000000
    for i = 0; i < self.frames.length(); i = i + 1 {
      let frame = self.frames[i]
      for values in [frame.state, frame.inputs] {
        if values.length() > 10000 {
          fail(i + 1, "too many trace port values")
        }
        for value in values {
          remaining -= value.to_string().length() + 2
          if remaining < 0 {
            fail(0, "trace JSON text budget exceeded")
          }
        }
      }
    }
    let text = self.to_json_string()
    if text.length() > 1000000 {
      fail(0, "trace JSON text budget exceeded")
    }
    Ok(text)
  } catch {
    Problem(d) => Err(d)
  }
}

///|
/// Unchecked compatibility encoder for traces known to fit schema v1.
/// Prefer try_to_json_string for model-generated or user-supplied traces.
/// Values are decimal strings to preserve exact integer semantics in every consumer.
pub fn Trace::to_json_string(self : Trace) -> String {
  let frames : Array[Json] = self.frames.map(frame => {
    Json::object(
      Map([
        (
          "state",
          Json::array(frame.state.map(x => Json::string(x.to_string()))),
        ),
        (
          "inputs",
          Json::array(frame.inputs.map(x => Json::string(x.to_string()))),
        ),
      ]),
    )
  })
  Json::object(
    Map([
      ("version", Json::number(1.0)),
      ("bad_index", Json::number(self.bad_index.to_double())),
      ("frames", Json::array(frames)),
    ]),
  ).stringify()
}

///|
fn json_values(value : Json, line : Int32) -> Array[UInt64] raise Failure {
  match value {
    Array(values) => {
      if values.length() > 10000 {
        fail(line, "too many trace port values")
      }
      let out = []
      for value in values {
        match value {
          String(word) => {
            if word.has_prefix("-") {
              fail(line, "trace values must be unsigned")
            }
            out.push(constant(word, 10, 64, line))
          }
          _ => fail(line, "trace values must be unsigned decimal strings")
        }
      }
      out
    }
    _ => {
      fail(line, "expected trace value array")
      []
    }
  }
}

///|
fn trace_integer(value : Json?) -> Int32 raise Failure {
  let text = match value {
    Some(Number(_, repr=Some(text))) => text
    _ =>
      raise Problem({ line: 0, message: "missing or invalid trace integer", })
  }
  let mut coefficient = 0
  let mut zeros = 0
  let mut fractional = false
  let mut scale = 0
  let mut exponent = 0
  let mut in_exponent = false
  let mut inverse = false
  for digit in text {
    match digit {
      '.' => fractional = true
      'e' | 'E' => in_exponent = true
      '-' => inverse = in_exponent
      '+' => ()
      _ => {
        let number = digit.to_int() - 48
        if in_exponent {
          if exponent <= text.length() + 5 {
            exponent = exponent * 10 + number
          }
        } else {
          if fractional {
            scale -= 1
          }
          if number == 0 {
            if coefficient != 0 {
              zeros += 1
            }
          } else {
            if zeros > 4 {
              fail(0, "trace integer out of range")
            }
            for pending = 0; pending < zeros; pending = pending + 1 {
              coefficient *= 10
            }
            zeros = 0
            coefficient = coefficient * 10 + number
            if coefficient > 10000 {
              fail(0, "trace integer out of range")
            }
          }
        }
      }
    }
  }
  if coefficient == 0 {
    return 0
  }
  scale += zeros + (if inverse { -exponent } else { exponent })
  if text[0] == '-' || scale < 0 || scale > 4 {
    fail(0, "invalid trace integer")
  }
  for power = 0; power < scale; power = power + 1 {
    coefficient *= 10
  }
  if coefficient > 10000 {
    fail(0, "trace integer out of range")
  }
  coefficient
}

///|
fn check_trace_depth(text : String) -> Unit raise Failure {
  let mut depth = 0
  let mut quoted = false
  let mut escaped = false
  for symbol in text {
    if escaped {
      escaped = false
    } else if quoted && symbol == '\\' {
      escaped = true
    } else if symbol == '"' {
      quoted = !quoted
    } else if !quoted {
      match symbol {
        '[' | '{' => {
          depth += 1
          if depth > 8 {
            fail(0, "trace JSON nesting budget exceeded")
          }
        }
        ']' | '}' => depth -= 1
        _ => ()
      }
    }
  }
}

///|
/// Parse bounded schema v1. Call Model::replay before trusting the trace.
pub fn parse_trace(text : String) -> Result[Trace, Diagnostic] {
  try {
    if text.length() > 1000000 {
      fail(0, "trace JSON text budget exceeded")
    }
    check_trace_depth(text)
    let value = @json.parse(
      text[:],
      preserve_number_repr=true,
      reject_duplicate_keys=true,
    ) catch {
      _ => {
        fail(0, "invalid trace JSON")
        Json::null()
      }
    }
    match value {
      Object(root) => {
        if root.length() != 3 || trace_integer(root.get("version")) != 1 {
          fail(0, "unsupported trace schema")
        }
        let bad_index = trace_integer(root.get("bad_index"))
        let raw = match root.get("frames") {
          Some(Array(a)) => a
          _ => {
            fail(0, "missing trace frames")
            []
          }
        }
        if raw.is_empty() || raw.length() > 65 {
          fail(0, "trace must have one to 65 frames")
        }
        let frames : Array[Frame] = []
        for i = 0; i < raw.length(); i = i + 1 {
          match raw[i] {
            Object(frame) => {
              if frame.length() != 2 {
                fail(i + 1, "unknown/missing frame field")
              }
              let state = match frame.get("state") {
                Some(v) => json_values(v, i + 1)
                None => {
                  fail(i + 1, "missing state values")
                  []
                }
              }
              let inputs = match frame.get("inputs") {
                Some(v) => json_values(v, i + 1)
                None => {
                  fail(i + 1, "missing input values")
                  []
                }
              }
              frames.push({ state, inputs, })
            }
            _ => fail(i + 1, "expected frame object")
          }
        }
        Ok({ frames, bad_index, })
      }
      _ => {
        fail(0, "expected trace object")
        Err({ line: 0, message: "invalid trace", })
      }
    }
  } catch {
    Problem(d) => Err(d)
  }
}
