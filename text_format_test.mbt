///|
test "BTOR2 symbols preserve embedded semicolons in both port views" {
  let source =
    #|; header
    #|1 sort bitvec 1
    #|2 input 1 bus;ready ; comment
    #|3 input 1 bus;valid
    #|4 state 1 s;;
    #|5 and 1 2 3
    #|6 bad 5 ; a property
  let model = @moonbtor.parse(source).unwrap()
  let names = ["bus;ready", "bus;valid"]
  assert_eq(model.input_ports().map(p => p.symbol), names)
  assert_eq(model.typed_input_ports().map(p => p.symbol), names)
  assert_eq(model.state_ports()[0].symbol, "s;;")
  assert_eq(model.typed_state_ports()[0].symbol, "s;;")
  assert_true(
    @moonbtor.parse("1 sort bitvec 1\n2 input 1;not-a-comment")
    is Err({ line: 2, .. }),
  )
  assert_true(@moonbtor.parse_dimacs("p cnf 1 1\n1 0;no") is Err(_))
}

///|
test "BTOR2 structural numbers reject padding but literals and zero bounds survive" {
  let start = "1 sort bitvec 1\n2 state 1 s\n"
  for
    tail in [
      "03 input 1", "3 input 01", "3 bad 02", "3 bad -02", "3 next 1 02 2", "3 sort bitvec 01",
      "3 sort array 01 1", "3 justice 01 2", "3 slice 1 2 00 0", "3 slice 1 2 0 00",
      "3 uext 1 2 00",
    ] {
    assert_true(@moonbtor.parse(start + tail) is Err({ line: 3, .. }))
  }
  let source =
    #|1 sort bitvec 1
    #|2 sort bitvec 8
    #|3 const 2 00000001
    #|4 consth 2 01
    #|5 constd 2 001
    #|6 slice 1 3 0 0
    #|7 uext 1 6 0
    #|8 bad 7
  let model = @moonbtor.parse(source).unwrap()
  assert_true(model.check(0) is Ok(Counterexample(_)))
  assert_true(@moonbtor.parse_dimacs("p cnf 01 01\n01 0") is Ok(_))
}

///|
test "physical model lines exclude one terminator, not real blank or comment lines" {
  let limits = {
    ..@moonbtor.ParseLimits::default(),
    max_lines: 3,
    max_line_length: 15,
  }
  for eol in ["\n", "\r\n"] {
    let text = "1 sort bitvec 1" + eol + "2 input 1 x" + eol + "3 bad 2"
    assert_true(@moonbtor.parse(text, limits~) is Ok(_))
    assert_true(@moonbtor.parse(text + eol, limits~) is Ok(_))
    for extra in [eol, ";", "4 output 2"] {
      assert_true(
        @moonbtor.parse(text + eol + extra, limits~) is Err({ line: 4, .. }),
      )
    }
    assert_true(
      @moonbtor.parse("1 sort bitvec 1 " + eol + "2 input 1", limits~)
      is Err({ line: 1, .. }),
    )
    assert_true(
      @moonbtor.parse(eol + ";" + eol + "bad" + eol, limits~)
      is Err({ line: 3, .. }),
    )
  }
}

///|
test "witness length charges content, including comment text, but not CRLF" {
  let m = @moonbtor.parse("1 sort bitvec 1\n2 one 1\n3 bad 2").unwrap()
  let comment = StringBuilder()
  for _ in 0..<16384 {
    comment.write_char(';')
  }
  let tail = "\r\nsat\r\nb0\r\n@0\r\n.\r\n"
  assert_true(m.read_witness(comment.to_string() + tail) is Ok(_))
  assert_true(
    m.read_witness(comment.to_string() + " " + tail) is Err({ line: 1, .. }),
  )
}

///|
test "witness accepts exactly 200000 physical lines and rejects a further blank" {
  let m = @moonbtor.parse("1 sort bitvec 1\n2 input 1\n3 bad 2").unwrap()
  let source = StringBuilder()
  for _ in 0..<199995 {
    source.write_string(";\n")
  }
  source.write_string("sat\nb0\n@0\n0 1\n.\n")
  let text = source.to_string()
  assert_eq(m.read_witness(text).unwrap().bad_hits, [(0, 0)])
  assert_true(m.read_witness(text + "\n") is Err({ line: 200001, .. }))
}

///|
test "charge each synthetic complement once and report the first over-budget reference" {
  let one = { ..@moonbtor.ParseLimits::default(), max_nodes: 1, }
  let source = "1 sort bitvec 1\n2 state 1 x\n"
  for row in ["3 bad -2", "3 next 1 2 -2", "3 justice 1 -2", "3 output -2"] {
    let text = source + row + "\n; unrelated line\n4 bad 99\n"
    assert_true(
      @moonbtor.parse(text, limits=one)
      is Err({ line: 3, message: "node budget exceeded", }),
    )
  }
  let two = { ..one, max_nodes: 2, }
  let repeated = source + "3 bad -2\n4 constraint -2\n5 output -2\n"
  assert_eq(@moonbtor.parse(repeated, limits=two).unwrap().node_count(), 2)
}
