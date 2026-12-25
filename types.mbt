///|
/// A located, non-secret diagnostic. Line zero denotes an API error.
#derive(Debug, Eq)
pub(all) struct Diagnostic {
  line : Int32
  message : String
}

///|
#derive(Debug)
suberror Failure {
  Problem(Diagnostic)
}

///|
fn fail(line : Int32, message : String) -> Unit raise Failure {
  raise Problem({ line, message, })
}

///|
/// A typed instruction. Operands are indices in the validated node array.
priv struct Node {
  id : Int32
  op : String
  width : Int32
  sort : ValueSort
  args : Array[Int32]
  params : Array[Int32]
  // Compact literal, extended by repeating its last bit to the declared width.
  value_bits : Array[Bool]
  symbol : String
  input_dependent : Bool
}

///|
fn Node::constant_bit(self : Node, i : Int32) -> Bool {
  self.value_bits[if i < self.value_bits.length() {
    i
  } else {
    self.value_bits.length() - 1
  }]
}

///|
/// An immutable validated model. No mutable internal arrays are returned.
struct Model {
  nodes : Array[Node]
  states : Array[Int32]
  inputs : Array[Int32]
  initial : Array[(Int32, Int32)]
  updates : Array[(Int32, Int32)]
  bad : Array[Int32]
  constraints : Array[Int32]
  outputs : Array[Int32]
  fair : Array[Int32]
  justice : Array[Array[Int32]]
}

///|
/// Parser limits, independent of the exact finite-domain execution budget.
#derive(Debug, Eq)
pub(all) struct ParseLimits {
  max_lines : Int32
  max_line_length : Int32
  max_nodes : Int32
  max_width : Int32
}

///|
pub fn ParseLimits::default() -> ParseLimits {
  {
    max_lines: 20000,
    max_line_length: 16384,
    max_nodes: 10000,
    max_width: 4096,
  }
}

///|
/// Stable declaration metadata for assigning inputs and interpreting traces.
#derive(Debug, Eq)
pub(all) struct Port {
  id : Int32
  width : Int32
  symbol : String
}

///|
pub fn Model::state_ports(self : Model) -> Array[Port] {
  self.states.map(i => {
    id: self.nodes[i].id,
    width: self.nodes[i].width,
    symbol: self.nodes[i].symbol,
  })
}

///|
pub fn Model::input_ports(self : Model) -> Array[Port] {
  self.inputs.map(i => {
    id: self.nodes[i].id,
    width: self.nodes[i].width,
    symbol: self.nodes[i].symbol,
  })
}

///|
pub fn Model::node_count(self : Model) -> Int32 {
  self.nodes.length()
}

///|
pub fn Model::bad_count(self : Model) -> Int32 {
  self.bad.length()
}

///|
fn mask(width : Int32) -> UInt64 {
  if width >= 64 {
    0UL.lnot()
  } else {
    (1UL << width) - 1UL
  }
}

///|
/// Arrays use increasing unsigned address order, each cell little endian.
#derive(Debug, Eq)
pub(all) struct TypedFrame {
  state : Array[Array[Bool]]
  inputs : Array[Array[Bool]]
}

///|
#derive(Debug, Eq)
pub(all) struct TypedPort {
  id : Int32
  width : Int32
  index_width : Int32
  symbol : String
}

///|
pub fn Model::typed_state_ports(self : Model) -> Array[TypedPort] {
  self.states.map(i => {
    id: self.nodes[i].id,
    width: self.nodes[i].width,
    index_width: self.nodes[i].index_width(),
    symbol: self.nodes[i].symbol,
  })
}

///|
pub fn Model::typed_input_ports(self : Model) -> Array[TypedPort] {
  self.inputs.map(i => {
    id: self.nodes[i].id,
    width: self.nodes[i].width,
    index_width: self.nodes[i].index_width(),
    symbol: self.nodes[i].symbol,
  })
}

///|
fn Node::size(self : Node) -> Int32 raise Failure {
  if self.sort.flat_bits > 1000000 {
    fail(0, "exact array expansion exceeds the 1000000-bit resource budget")
  }
  self.sort.flat_bits
}

///|
/// A structural BTOR2 sort, with arrays in unsigned flattened index order.
struct ValueSort {
  key : Int32
  leaf_width : Int32
  flat_bits : Int32
  parts : (ValueSort, ValueSort)?
}

///|
pub fn ValueSort::bit_width(self : ValueSort) -> Int32? {
  if self.parts is None {
    Some(self.leaf_width)
  } else {
    None
  }
}

///|
pub fn ValueSort::array_parts(self : ValueSort) -> (ValueSort, ValueSort)? {
  self.parts
}

///|
/// None means exact expansion exceeds the implementation's bit budget.
pub fn ValueSort::flattened_width(self : ValueSort) -> Int32? {
  if self.flat_bits > 1000000 {
    None
  } else {
    Some(self.flat_bits)
  }
}

///|
pub fn Model::state_sort(self : Model, ordinal : Int32) -> ValueSort? {
  if ordinal < 0 || ordinal >= self.states.length() {
    None
  } else {
    Some(self.nodes[self.states[ordinal]].sort)
  }
}

///|
pub fn Model::input_sort(self : Model, ordinal : Int32) -> ValueSort? {
  if ordinal < 0 || ordinal >= self.inputs.length() {
    None
  } else {
    Some(self.nodes[self.inputs[ordinal]].sort)
  }
}

///|
fn Node::index_width(self : Node) -> Int32 {
  match self.sort.parts {
    None => 0
    Some((index, _)) => index.flat_bits
  }
}

///|
/// Callers validate the (positive) frame count before budgeting. Charge the
/// full retained trace before allocating any frame or constructing a CNF.
fn Model::check_frame_budget(
  self : Model,
  frames : Int32,
) -> Unit raise Failure {
  ignore(self.remaining_work(frames, symbolic=false))
}

///|
/// Reserve static work for all frames. Only symbolic barrel stages depend on
/// the actual literals after constant propagation; charge those in the encoder.
fn Model::remaining_work(
  self : Model,
  frames : Int32,
  symbolic~ : Bool,
) -> Int32 raise Failure {
  let mut work = 0L
  let mut bits = 0
  for n in self.nodes {
    let width = n.size()
    bits += width
    if bits > 1000000 / frames {
      fail(0, "frame bit allocation budget exhausted")
    }
    let size = width.to_int64()
    let cost = match n.op {
      "umulo" | "smulo" => {
        // A one-bit result still requires a full product of widened operands.
        let widened = self.nodes[n.args[0]].size().to_int64() * 2L
        widened * widened * 4L
      }
      "mul" | "udiv" | "urem" | "sdiv" | "srem" | "smod" => size * size * 4L
      "eq"
      | "neq"
      | "redand"
      | "redor"
      | "redxor"
      | "ult"
      | "ulte"
      | "ugt"
      | "ugte"
      | "slt"
      | "slte"
      | "sgt"
      | "sgte"
      | "sdivo"
      | "saddo"
      | "uaddo"
      | "ssubo"
      | "usubo" => self.nodes[n.args[0]].size().to_int64()
      "read" if symbolic => self.nodes[n.args[0]].size().to_int64()
      _ => size
    }
    work += cost
    if work > 20000000L / frames.to_int64() {
      fail(0, "arithmetic work budget exhausted")
    }
  }
  20000000 - work.to_int() * frames
}
