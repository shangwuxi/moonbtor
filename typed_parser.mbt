///|
fn abs_id(id : Int32) -> Int32 {
  if id < 0 {
    -id
  } else {
    id
  }
}

///|
fn constant_source(nodes : Array[Node], i : Int32) -> Bool {
  let n = nodes[i]
  if n.id < 0 {
    return constant_source(nodes, n.args[0])
  }
  n.op == "zero" ||
  n.op == "one" ||
  n.op == "ones" ||
  n.op == "const" ||
  n.op == "consth" ||
  n.op == "constd"
}

///|
fn sort_ref(
  sorts : Map[Int32, ValueSort],
  text : String,
  line : Int32,
) -> ValueSort raise Failure {
  match sorts.get(model_natural(text, line)) {
    Some(s) => s
    None => raise Problem({ line, message: "unknown sort", })
  }
}

///|
/// Complement references are represented by shared synthetic NOT nodes.
fn reference(
  text : String,
  ids : Map[Int32, Int32],
  nodes : Array[Node],
  line : Int32,
  max_nodes : Int32,
) -> Int32 raise Failure {
  if text.length() == 0 || text[0] != '-' {
    return lookup(ids, model_natural(text, line), line)
  }
  let id = model_natural(text[1:].to_owned(), line)
  let source = lookup(ids, id, line)
  if nodes[source].sort.parts is Some(_) {
    fail(line, "array references cannot be complemented")
  }
  match ids.get(-id) {
    Some(i) => i
    None => {
      if nodes.length() >= max_nodes {
        fail(line, "node budget exceeded")
      }
      let n = nodes[source]
      let i = nodes.length()
      nodes.push({
        id: -id,
        op: "not",
        width: n.width,
        sort: n.sort,
        args: [source],
        params: [],
        value_bits: [],
        symbol: "",
        input_dependent: n.input_dependent,
      })
      ids[-id] = i
      i
    }
  }
}

///|
fn parse_bits(
  text : String,
  base : Int32,
  width : Int32,
  line : Int32,
) -> Array[Bool] raise Failure {
  let negative = text.length() > 0 && text[0] == '-'
  if negative && base != 10 {
    fail(line, "only decimal constants may be negative")
  }
  let start = if negative { 1 } else { 0 }
  if text.length() == start {
    fail(line, "empty constant")
  }
  // Fold at most 28 bits at once. Even carry + factor fits in Int32.
  // Keep only significant bits: a long prefix of zeros costs no word scans.
  let out : Array[Bool] = []
  let mut factor = 1
  let mut chunk = 0
  for j = start; j < text.length(); j = j + 1 {
    let c = text[j].to_int()
    let d = if c >= 48 && c <= 57 {
      c - 48
    } else if c >= 65 && c <= 70 {
      c - 55
    } else if c >= 97 && c <= 102 {
      c - 87
    } else {
      -1
    }
    if d < 0 || d >= base {
      fail(line, "invalid constant digit")
    }
    factor *= base
    chunk = chunk * base + d
    if factor >= 100000000 || j + 1 == text.length() {
      let mut carry = chunk
      for i = 0; i < out.length(); i = i + 1 {
        carry += if out[i] { factor } else { 0 }
        out[i] = carry % 2 == 1
        carry /= 2
      }
      while carry != 0 {
        if out.length() == width {
          fail(line, "constant does not fit declared width")
        }
        out.push(carry % 2 == 1)
        carry /= 2
      }
      factor = 1
      chunk = 0
    }
  }
  if negative {
    // The only full-width negative magnitude that fits is the signed minimum.
    // btor2tools also counts the sign of -0 when width is one.
    if (width == 1 && out.is_empty()) ||
      (out.length() == width && out.iter().take(width - 1).any(x => x)) {
      fail(line, "negative constant does not fit signed width")
    }
  }
  // Preserve one extension bit unless the entire declared word is present.
  if out.length() < width {
    out.push(false)
  }
  if negative {
    concrete_neg(out)
  } else {
    out
  }
}

///|
fn validate_typed_op(
  op : String,
  sort : ValueSort,
  args : Array[Int32],
  params : Array[Int32],
  nodes : Array[Node],
  line : Int32,
) -> Unit raise Failure {
  let a = nodes[args[0]]
  if op == "read" || op == "write" {
    match a.sort.parts {
      Some((index, element)) =>
        if nodes[args[1]].sort.key != index.key ||
          (if op == "read" {
            sort.key != element.key
          } else {
            sort.key != a.sort.key || nodes[args[2]].sort.key != element.key
          }) {
          fail(line, op + " sort mismatch")
        }
      None => fail(line, op + " requires an array")
    }
  } else if op == "ite" {
    if a.sort.bit_width() != Some(1) ||
      nodes[args[1]].sort.key != sort.key ||
      nodes[args[2]].sort.key != sort.key {
      fail(line, "ite sort mismatch")
    }
  } else if op == "eq" || op == "neq" {
    if sort.bit_width() != Some(1) || a.sort.key != nodes[args[1]].sort.key {
      fail(line, "equality sort mismatch")
    }
  } else {
    if sort.parts is Some(_) || args.any(i => nodes[i].sort.parts is Some(_)) {
      fail(line, "operator requires bit-vector operands")
    }
    validate_op(op, sort.leaf_width, args, params, nodes, line)
  }
}
