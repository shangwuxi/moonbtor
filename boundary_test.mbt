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

///|
test "one-bit comparisons charge the full arrays and every retained frame" {
  let src = StringBuilder()
  src.write_string(
    "1 sort bitvec 17\n2 sort bitvec 1\n3 sort array 1 2\n4 input 3\n5 input 3\n6 one 2\n7 bad 6\n",
  )
  let bits = Array::make(131072, false)
  let frame : @moonbtor.TypedFrame = { state: [], inputs: [bits, bits], }
  for i in 0..<151 {
    if i == 75 {
      let m = @moonbtor.parse(src.to_string()).unwrap()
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
    if i == 150 {
      // (2 inputs + 150 comparisons) * 131072 + 1 = 19922945.
      assert_eq(
        @moonbtor.parse(src.to_string()).unwrap().observe_typed(frame).unwrap().bad,
        [true],
      )
    }
    let op = if i % 2 == 0 { "eq" } else { "neq" }
    src.write_string("\{8+i} \{op} 2 4 5\n")
  }
  let m = @moonbtor.parse(src.to_string()).unwrap()
  assert_true(
    m.observe_typed(frame) is Err(e) &&
    e.message == "arithmetic work budget exhausted",
  )
  assert_true(
    m.query(0) is Err(e) && e.message == "arithmetic work budget exhausted",
  )
  assert_true(m.check_typed(0) is Ok(Unknown(_)))
}

///|
test "symbolic reads charge each address domain before constructing either query" {
  let src = StringBuilder()
  src.write_string(
    "1 sort bitvec 17\n2 sort bitvec 1\n3 sort array 1 2\n4 input 3\n5 zero 1\n6 one 2\n7 bad 6\n",
  )
  for i in 8..<160 {
    src.write_string("\{i} read 2 4 5\n")
  }
  let m = @moonbtor.parse(src.to_string()).unwrap()
  assert_true(
    m.query(0) is Err(e) && e.message == "arithmetic work budget exhausted",
  )
  assert_true(
    m.lasso_query(1, 0) is Err(e) &&
    e.message == "arithmetic work budget exhausted",
  )
  // Concrete reads index just the selected bit.
  assert_eq(
    m
    .observe_typed({ state: [], inputs: [Array::make(131072, false)], })
    .unwrap().bad,
    [true],
  )
}

///|
test "large literal parsing preserves high bits, sign extension and exact overflow" {
  let zeros = "0".repeat(15000)
  let prefix = "1 sort bitvec 65\n2 sort bitvec 1\n3 one 2\n4 bad 3\n"
  let top = Array::makei(65, i => i == 64)
  for
    (op, digits, expected) in [
      ("constd", zeros + "18446744073709551616", top),
      ("constd", "-" + zeros + "18446744073709551616", top),
      ("constd", "-3", Array::makei(65, i => i != 1)),
      ("consth", zeros + "1Ffffffffffffffff", Array::make(65, true)),
      ("const", "1" + "0".repeat(64), top),
      ("constd", zeros, Array::make(65, false)),
    ] {
    let m = @moonbtor.parse(prefix + "5 \{op} 1 \{digits}\n6 output 5").unwrap()
    assert_eq(m.observe_typed({ state: [], inputs: [], }).unwrap().outputs, [
      expected,
    ])
    assert_eq(
      m.query(0).unwrap().literals(0, 5).unwrap(),
      expected.map(b => if b { 1 } else { -1 }),
    )
  }
  for
    literal in [
      "constd 1 36893488147419103232",
      "constd 1 -18446744073709551617",
      "consth 1 20000000000000000",
      "constd 1 " + zeros + "x1",
    ] {
    assert_true(
      @moonbtor.parse(prefix + "5 " + literal) is Err(e) && e.line == 5,
    )
  }
}

///|
test "maximum width constant barrel operations use all amount bits" {
  let prefix = "1 sort bitvec 4096\n2 sort bitvec 1\n3 one 1\n4 ones 1\n5 one 2\n6 bad 5\n"
  for
    (op, data, hot) in [
      ("sll", 3, -1),
      ("srl", 4, -1),
      ("sra", 4, -2),
      ("rol", 3, 4095),
      ("ror", 3, 1),
    ] {
    let m = @moonbtor.parse(prefix + "7 \{op} 1 \{data} 4\n8 output 7").unwrap()
    let expected = Array::makei(4096, i => hot == -2 || i == hot)
    assert_eq(
      m.query(0).unwrap().literals(0, 7).unwrap(),
      expected.map(b => if b { 1 } else { -1 }),
    )
    assert_eq(m.observe_typed({ state: [], inputs: [], }).unwrap().outputs, [
      expected,
    ])
  }
}

///|
test "mixed symbolic amount handles saturation and rotation modulo odd width" {
  // The free low two bits select distances 16..19. 17 = 10001 in five bits.
  let prefix = "1 sort bitvec 5\n2 sort bitvec 1\n3 const 1 10001\n4 input 1\n5 const 1 00011\n6 and 1 4 5\n7 const 1 10000\n8 or 1 6 7\n"
  for
    (op, answers) in [
      ("sll", [0, 0, 0, 0]),
      ("srl", [0, 0, 0, 0]),
      ("sra", [31, 31, 31, 31]),
      ("rol", [3, 6, 12, 24]),
      ("ror", [24, 12, 6, 3]),
    ] {
    for j in 0..<4 {
      let m = @moonbtor.parse(
        prefix +
        "9 \{op} 1 3 8\n10 constd 1 \{j}\n11 eq 2 4 10\n12 constraint 11\n13 constd 1 \{answers[j]}\n14 eq 2 9 13\n15 bad 14",
      ).unwrap()
      assert_true(m.check(0) is Ok(Counterexample(_)))
      assert_true(m.query(0).unwrap().formula().solve() is Satisfiable(_))
    }
  }
}

///|
test "large state lists keep init and next separate and reject late duplicates" {
  let src = StringBuilder()
  src.write_string("1 sort bitvec 1\n2 zero 1\n")
  for i in 0..<6000 {
    let id = 3 + i * 3
    src.write_string(
      "\{id} state 1\n\{id+1} init 1 \{id} 2\n\{id+2} next 1 \{id} \{id}\n",
    )
  }
  let text = src.to_string()
  assert_eq(@moonbtor.parse(text).unwrap().state_ports().length(), 6000)
  for op in ["init", "next"] {
    assert_true(
      @moonbtor.parse(text + "18003 \{op} 1 18000 2") is Err(e) &&
      e.line == 18003 &&
      e.message == "duplicate init/next assignment",
    )
  }
}

///|
test "downstream metadata distinguishes declaration ordinals, frames and clauses" {
  let m = @moonbtor.parse(
    "1 sort bitvec 1\n2 sort bitvec 3\n3 sort array 1 2\n4 input 3 mem\n5 input 1 flag\n6 bad 5",
  ).unwrap()
  assert_true(m.input_sort(-1) is None)
  assert_true(m.input_sort(2) is None)
  let mem = m.input_sort(0).unwrap()
  assert_true(mem.bit_width() is None)
  let (index, cell) = mem.array_parts().unwrap()
  assert_eq(index.bit_width(), Some(1))
  assert_eq(cell.bit_width(), Some(3))
  assert_eq(mem.flattened_width(), Some(6))
  assert_eq(m.input_sort(1).unwrap().bit_width(), Some(1))
  for depth in [0, 1, 64] {
    let q = m.query(depth).unwrap()
    assert_eq(q.depth(), depth)
    let f = q.formula()
    // One true literal, then seven fresh input bits per frame. Only the
    // constant and the final flag are constrained by unit clauses.
    let last = 1 + 7 * (depth + 1)
    assert_eq(f.variable_count(), last)
    assert_eq(f.clause_count(), 2)
    assert_eq(f.clause(0), Some([1]))
    assert_eq(f.clause(1), Some([last]))
    assert_eq(f.clause(2), None)
    assert_eq(q.literals(depth, 5), Some([last]))
    assert_eq(q.literals(depth + 1, 5), None)
    let copy = f.clause(1).unwrap()
    copy[0] = 0
    assert_eq(f.clause(1), Some([last]))
  }
  let cycle = m.lasso_query(3, 1).unwrap()
  assert_eq(cycle.depth(), 3)
  assert_eq(cycle.formula().clause_count(), 1)
}
