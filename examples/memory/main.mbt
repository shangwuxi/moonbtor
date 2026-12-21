///|
fn main raise {
  let model = @moonbtor.parse(
    "1 sort bitvec 1\n2 sort bitvec 2\n3 sort array 2 2\n4 zero 2\n5 state 3 mem\n6 init 3 5 4\n7 input 2 addr\n8 input 2 data\n9 write 3 5 7 8\n10 next 3 5 9\n11 read 2 5 7\n12 neq 1 11 4\n13 bad 12",
  ).unwrap()
  let q = model.query(1).unwrap()
  let action = @env.get_env_var("MOONBTOR_ACTION").unwrap_or("")
  if action == "export" {
    println(q.formula().to_dimacs())
    return
  }
  if action == "decode" {
    let assignment = q
      .formula()
      .parse_assignment(@env.get_env_var("MOONBTOR_ASSIGNMENT").unwrap())
      .unwrap()
    let trace = q.decode_typed(assignment).unwrap()
    verify_memory_trace(model, trace)
    println("external array assignment decoded and independently replayed")
    return
  }
  assert_true(model.check_typed(0) is Ok(BoundedSafe(0)))
  match model.check_typed(2).unwrap() {
    Counterexample(trace) => {
      verify_memory_trace(model, trace)
      println(
        "array counterexample: 1 transition, exact 4-cell memory, replay passed",
      )
      println("witness round trip passed, changed read address rejected")
    }
    _ => panic()
  }
}

///|
/// Only the written address can hold a nonzero value after the first step.
fn verify_memory_trace(
  model : @moonbtor.Model,
  trace : @moonbtor.TypedTrace,
) -> Unit raise {
  assert_eq(trace.frames.length(), 2)
  let first = trace.frames[0]
  let last = trace.frames[1]
  assert_eq(first.inputs[0], last.inputs[0])
  assert_true(first.inputs[1].any(bit => bit))
  model.replay_typed(trace).unwrap()
  let text = model.write_witness(trace).unwrap()
  let restored = model.read_witness(text).unwrap()
  assert_eq(restored.bad_hits, [(0, 1)])
  assert_eq(restored.frames, trace.frames)
  model.replay_typed({ ..trace, frames: restored.frames, }).unwrap()

  // Change only the read address, leaving the write and both states intact.
  let inputs = last.inputs.copy()
  let other = inputs[0].copy()
  other[0] = !other[0]
  inputs[0] = other
  let changed = { ..trace, frames: [first, { ..last, inputs, }], }
  assert_eq(model.observe_typed(changed.frames[1]).unwrap().bad, [false])
  assert_true(model.replay_typed(changed) is Err(_))
  assert_true(model.write_witness(changed) is Err(_))
}
