///|
test "bit-vector width limits preserve valid ports and identify the failing sort" {
  for width in [33, 4096] {
    let source = "1 sort bitvec \{width}\n2 input 1"
    let model = @moonbtor.parse(source).unwrap()
    assert_eq(model.typed_input_ports()[0].width, width)
  }
  for width in [0, 4097] {
    let source = "; header\n1 sort bitvec \{width}\n2 input 1"
    assert_true(
      @moonbtor.parse(source)
      is Err(
        { line: 2, message: "bit-vector width outside parser resource limit", },
      ),
    )
  }
}

///|
test "typed sorts constants and located errors" {
  assert_eq(
    @moonbtor.parse("1 sort bitvec 3\n2 const 1 101\n3 output 2")
    .unwrap()
    .node_count(),
    1,
  )
  assert_true(
    @moonbtor.parse("1 sort bitvec 1")
    is Err({ line: 0, message: "model has no value nodes", }),
  )
  assert_true(@moonbtor.parse("1 sort bitvec 2\n2 const 1 111") is Err(_))
  assert_true(@moonbtor.parse("1 sort bitvec 2\n2 constd 1 4") is Err(_))
  assert_eq(
    @moonbtor.parse("1 sort bitvec 2\n2 constd 1 -2").unwrap().node_count(),
    1,
  )
}

///|
test "references instruction tags and arity are checked" {
  assert_true(@moonbtor.parse("1 sort bitvec 2\n2 not 1 4") is Err(_))
  assert_true(@moonbtor.parse("1 sort bitvec 2\n2 input 1\n2 zero 1") is Err(_))
  assert_true(@moonbtor.parse("1 sort bitvec 2\n2 read 1 1 1") is Err(_))
  assert_true(@moonbtor.parse("1 sort bitvec 2\n2 input 1\n3 bad 2") is Err(_))
}
