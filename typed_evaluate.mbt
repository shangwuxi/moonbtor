///|
#derive(Debug, Eq)
pub(all) struct TypedObservation {
  next_state : Array[Array[Bool]?]
  outputs : Array[Array[Bool]]
  bad : Array[Bool]
  constraints_hold : Bool
  fair : Array[Bool]
  justice : Array[Array[Bool]]
}

///|
fn Model::typed_values(
  self : Model,
  frame : TypedFrame,
  initialize~ : Bool = false,
) -> Array[Array[Bool]] raise Failure {
  self.check_frame_budget(1)
  if frame.state.length() != self.states.length() ||
    frame.inputs.length() != self.inputs.length() {
    fail(0, "state/input assignment count mismatch")
  }
  let result : Array[Array[Bool]] = Array::makei(self.nodes.length(), _ => [])
  for
    (ports, values) in [(self.states, frame.state), (self.inputs, frame.inputs)] {
    for i = 0; i < ports.length(); i = i + 1 {
      let n = ports[i]
      if values[i].length() != self.nodes[n].size() {
        fail(0, "typed assignment width does not match sort")
      }
      result[n] = values[i].copy()
    }
  }
  let sources : Map[Int32, Int32] = Map([])
  if initialize {
    for (target, source) in self.initial {
      sources[target] = source
    }
  }
  for i = 0; i < self.nodes.length(); i = i + 1 {
    let n = self.nodes[i]
    if sources.get(i) is Some(source) {
      // A synthetic complement can be appended after the state it initializes.
      let source_node = self.nodes[source]
      let inverted = source_node.id < 0
      let value = if inverted {
        result[source_node.args[0]]
      } else {
        result[source]
      }
      if value.is_empty() {
        fail(0, "initial source is unavailable")
      }
      result[i] = Array::makei(result[i].length(), j => {
        value[j % value.length()] != inverted
      })
    } else if n.op != "state" && n.op != "input" {
      result[i] = concrete_operation(n, result)
      if result[i].length() != n.size() {
        fail(0, "internal concrete operation size mismatch")
      }
    }
  }
  result
}

///|
fn Model::next_sources(self : Model) -> Map[Int32, Int32] {
  let updates : Map[Int32, Int32] = Map([])
  for (target, source) in self.updates {
    updates[target] = source
  }
  updates
}

///|
pub fn Model::observe_typed(
  self : Model,
  frame : TypedFrame,
) -> Result[TypedObservation, Diagnostic] {
  try {
    // Repeated output references each return an independent, mutable copy.
    let mut output_bits = 0
    for i in self.outputs {
      output_bits += self.nodes[i].size()
      if output_bits > 1000000 {
        fail(0, "output bit allocation budget exhausted")
      }
    }
    let values = self.typed_values(frame)
    let updates = self.next_sources()
    let next_state = self.states.map(s => {
      updates.get(s).map(i => values[i].copy())
    })
    Ok({
      next_state,
      outputs: self.outputs.map(i => values[i].copy()),
      bad: self.bad.map(i => values[i][0]),
      constraints_hold: self.constraints.all(i => values[i][0]),
      fair: self.fair.map(i => values[i][0]),
      justice: self.justice.map(group => group.map(i => values[i][0])),
    })
  } catch {
    Problem(d) => Err(d)
  }
}

///|
fn Model::check_scalar(self : Model) -> Unit raise Failure {
  if self.nodes.any(n => n.sort.parts is Some(_) || n.width > 64) {
    fail(0, "use typed API for arrays or bit-vectors wider than 64 bits")
  }
}
