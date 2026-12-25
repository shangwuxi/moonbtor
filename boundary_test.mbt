///|
test "dec wraps at the declared width in both polarities" {
  for w in [1, 63, 64, 65, 127, 128, 4096] {
    let src = "1 sort bitvec \{w}\n2 sort bitvec 1\n3 zero 1\n4 dec 1 3\n5 redand 2 4\n6 bad 5\n7 bad -5"
    let m = @moonbtor.parse(src).unwrap()
    assert_eq(m.observe_typed({ state: [], inputs: [], }).unwrap().bad, [
      true, false,
    ])
    assert_true(
      m.check_typed(0) is Ok(Counterexample(_)),
      msg="missing dec(0) at width \{w}",
    )
    assert_true(m.check_typed(0, bad_index=1) is Ok(BoundedSafe(0)))
  }
}

///|
test "symbolic decrement borrows across bit 64, and the shortest trace replays" {
  let m = @moonbtor.parse(
    "1 sort bitvec 65\n2 sort bitvec 1\n3 zero 1\n4 state 1 x\n5 init 1 4 3\n6 dec 1 4\n7 next 1 4 6\n8 redand 2 4\n9 bad 8",
  ).unwrap()
  let w = m.read_witness("sat\nb0\n@0\n@1\n.\n").unwrap()
  assert_eq(w.bad_hits, [(0, 1)])
  assert_true(m.check_typed(0) is Ok(BoundedSafe(0)))
  match m.check_typed(1).unwrap() {
    Counterexample(t) => {
      assert_eq(t.frames, w.frames)
      assert_true(m.replay_typed(t) is Ok(_))
    }
    _ => fail("missed countdown wraparound")
  }
  let borrow = @moonbtor.parse(
    "1 sort bitvec 65\n2 sort bitvec 1\n3 constd 1 18446744073709551616\n4 dec 1 3\n5 constd 1 18446744073709551615\n6 eq 2 4 5\n7 bad 6",
  ).unwrap()
  assert_true(borrow.check_typed(0) is Ok(Counterexample(_)))
}

///|
test "overflow multiplication budgets use both widened operands and all frames" {
  for op in ["umulo", "smulo"] {
    for w in [8, 800, 1118, 2300] {
      let m = @moonbtor.parse(
        "1 sort bitvec \{w}\n2 sort bitvec 1\n3 ones 1\n4 ones 1\n5 \{op} 2 3 4\n6 bad 5",
      ).unwrap()
      let frame : @moonbtor.TypedFrame = { state: [], inputs: [], }
      if w >= 1118 {
        assert_true(m.observe_typed(frame) is Err(_))
        assert_true(m.query(0) is Err(_))
        assert_true(m.check_typed(0) is Ok(Unknown(_)))
      } else {
        assert_eq(m.observe_typed(frame).unwrap().bad, [op == "umulo"])
        if w == 800 {
          assert_true(
            m.replay_typed({
              frames: [frame, frame],
              bad_index: 0,
              loop_start: None,
              justice_index: None,
            })
            is Err(e) &&
            e.message == "arithmetic work budget exhausted",
          )
        }
      }
    }
  }
}

///|
test "typed replay refuses the same aggregate frame size as query and witness" {
  let m = @moonbtor.parse(
    "1 sort bitvec 1\n2 sort bitvec 14\n3 sort array 2 1\n4 input 3\n5 one 1\n6 bad 5",
  ).unwrap()
  let frame : @moonbtor.TypedFrame = {
    state: [],
    inputs: [Array::make(16384, false)],
  }
  for k in [61, 62] {
    let t : @moonbtor.TypedTrace = {
      frames: Array::make(k, frame),
      bad_index: 0,
      loop_start: None,
      justice_index: None,
    }
    assert_eq(m.replay_typed(t) is Ok(_), k == 61)
    assert_eq(m.write_witness(t) is Ok(_), k == 61)
  }
}

///|
test "witness replay retains the implicit closing edge without increasing search depth" {
  for period in [64, 65] {
    let last = period - 1
    let m = @moonbtor.parse(
      "1 sort bitvec 7\n2 sort bitvec 1\n3 zero 1\n4 state 1 x\n5 init 1 4 3\n6 constd 1 \{last}\n7 eq 2 4 6\n8 inc 1 4\n9 ite 1 7 3 8\n10 next 1 4 9\n11 fair 7\n12 justice 1 7",
    ).unwrap()
    let text = StringBuilder()
    text.write_string("sat\nj0\n")
    for t = 0; t < period; t = t + 1 {
      text.write_string("@\{t}\n")
    }
    text.write_string(".\n")
    let w = m.read_witness(text.to_string()).unwrap()
    assert_eq(w.loop_start, Some(0))
    let frames = w.frames.copy()
    frames.push(frames[0])
    let trace : @moonbtor.TypedTrace = {
      frames,
      bad_index: -1,
      loop_start: Some(0),
      justice_index: Some(0),
    }
    assert_true(m.replay_typed(trace) is Ok(_))
    let again = m.read_witness(m.write_witness(trace).unwrap()).unwrap()
    assert_eq(again.frames, w.frames)
    assert_eq(
      m.lasso_query(period, 0, justice_index=Some(0)) is Ok(_),
      period == 64,
    )
    frames.push(frames[0])
    assert_true(m.replay_typed(trace) is Err(_))
  }
}

///|
test "typed observation budgets repeated wide output copies independently" {
  let src = StringBuilder()
  src.write_string("1 sort bitvec 4096\n2 ones 1\n")
  for i = 3; i < 247; i = i + 1 {
    src.write_string("\{i} output 2\n")
  }
  let f : @moonbtor.TypedFrame = { state: [], inputs: [], }
  let obs = @moonbtor.parse(src.to_string()).unwrap().observe_typed(f).unwrap()
  assert_eq(obs.outputs.length(), 244)
  obs.outputs[0][0] = false
  assert_true(obs.outputs[1][0])
  src.write_string("247 output 2\n")
  assert_true(
    @moonbtor.parse(src.to_string()).unwrap().observe_typed(f) is Err(_),
  )
}

///|
test "step only materializes state and inputs, without copying observation outputs" {
  let src = StringBuilder()
  src.write_string(
    "1 sort bitvec 4096\n2 ones 1\n3 sort bitvec 1\n4 input 3\n5 state 3\n6 state 3\n7 next 3 5 4\n",
  )
  for i = 8; i < 253; i = i + 1 {
    src.write_string("\{i} output 2\n")
  }
  let m = @moonbtor.parse(src.to_string()).unwrap()
  let f : @moonbtor.TypedFrame = {
    state: [[false], [false]],
    inputs: [[true]],
  }
  assert_true(m.observe_typed(f) is Err(_))
  let bit = [true]
  let next = m.step_typed(f, [bit], [bit]).unwrap()
  assert_eq(next.state, [[true], [true]])
  assert_eq(next.inputs, [[true]])
  bit[0] = false
  next.state[0][0] = false
  next.inputs[0][0] = false
  assert_true(f.inputs[0][0])
  assert_true(next.state[1][0])
  assert_true(m.step_typed(f, [], [[true]]) is Err(_))
  assert_true(m.step_typed(f, [[true]], [[true, false]]) is Err(_))
  assert_true(m.step_typed(f, [[true]], []) is Err(_))
  assert_true(m.step_typed(f, [[true]], [[false], [false]]) is Err(_))
  let shared = Array::make(4096, false)
  assert_true(m.step_typed(f, Array::make(245, shared), [[false]]) is Err(_))
}
