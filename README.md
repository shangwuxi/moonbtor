# MoonBTOR

[![验证](https://github.com/shangwuxi/moonbtor/actions/workflows/ci.yml/badge.svg)](https://github.com/shangwuxi/moonbtor/actions/workflows/ci.yml)

MoonBTOR 是用 MoonBit 实现的 BTOR2 状态模型执行与有界验证库。面向硬件模型调试、外部 SAT 工具集成、教学及测试系统，提供类型检查、精确位向量与数组执行、时序展开、DIMACS、反例解码和独立重放。

**0.2.0 不再将数组、除余或溢出谓词排除在项目目标之外**：已实现非嵌套数组、标准位向量算子、负引用，以及 fair/justice 的有限闭环查询。长期目标是对齐常用 BTOR2 标准输入与工作流；当前实现边界和资源上限见[兼容矩阵](docs/compatibility.md)，不声称无条件兼容所有模型或完成无界证明。

`0.3.0` 增加嵌套数组执行/CNF 与 BTOR2 SAT witness 编解码；功能及限制以源码和下方兼容矩阵为准。

## 安装与环境

模块：[`shangwuxi/moonbtor@0.3.7`](https://mooncakes.io/docs/shangwuxi/moonbtor@0.3.7)。本版验证环境为 `moonc` 和 `moonbitlang/core` `1.0.0-rc3+59b6157b9`、`moon` 和 `moonrun` `0.1.20261218`。Linux x86-64 的 CI 安装脚本同时核对编译工具包与标准库的 SHA-256。

```sh
moon add shangwuxi/moonbtor@0.3.7
```

在消费者 `moon.pkg` 导入：

```moonbit
import {
  "shangwuxi/moonbtor",
}
pkgtype(kind: "executable")
```

GitHub CI 在安装时校验上述三个版本。MoonCakes 发布校验使用同一工具链；MoonCakes 服务端文档构建器由平台管理，包作者不能通过此配置指定其版本。

支持 `wasm-gc`（默认）、`wasm`、`js` 和 `native`；JS 需要 Node.js，native 需要支持的 C 编译环境。Linux 四目标由 CI 检查。生产库没有第三方 SAT 或 Python/Z3 运行依赖。

## 可复现快速开始

```sh
git clone https://github.com/shangwuxi/moonbtor.git
cd moonbtor
moon run examples/counter
moon run examples/memory
moon run examples/lasso
moon run examples/witness
moon run examples/simulate
python tools/external_roundtrip.py js
```

以下完整 `main.mbt` 可直接在消费者运行，输出第 3 帧到达 bad 的计数器反例：

```moonbit
fn main {
  let source =
    "1 sort bitvec 2\n2 sort bitvec 1\n3 zero 1\n4 state 1 count\n5 init 1 4 3\n6 inc 1 4\n7 next 1 4 6\n8 constd 1 3\n9 eq 2 4 8\n10 bad 9 overflow"
  let limits = @moonbtor.ParseLimits::default()
  let model = @moonbtor.parse(source, limits=limits).unwrap()
  match model.check(5).unwrap() {
    Counterexample(trace) => println(trace.try_to_json_string().unwrap())
    BoundedSafe(k) => println("bounded safe through frame \{k}")
    Unknown(reason) => println(reason)
  }
}
```

`check` 返回最短反例、`BoundedSafe(k)` 或 `Unknown(reason)`。**BoundedSafe 仅表示 0..k 帧内没有符合约束的所选 bad，不是无界安全证明。** 多个 bad 按声明顺序选择，默认第 0 项，例如 `model.check(5, bad_index=1)`。深度 0 检查初始帧。

## 三个完整场景

|使用者及输入|处理过程|结果和入口|
|---|---|---|
|硬件工程师输入包含存储器的 BTOR2 模型|数组完整地址域位展开，求解初始化、读写和同步 next|找到 1 步存储器 bad；typed 解码并独立重放，`examples/memory`|
|验证工具集成者输入状态模型及外部 SAT 结果|导出 DIMACS，逐子句核验完整赋值，解码输入/状态，再具体执行|可重放反例；`examples/export`、`examples/external`、`tools/z3_interop.py`|
|教学或测试系统输入逐拍赋值或公平条件|具体求值与同步更新；或构建 fair/justice 闭环查询|累加器逐帧结果、篡改拒绝、0→1→0 公平闭环；`examples/simulate`、`examples/lasso`|

### 如何核对存储器反例

运行 `moon run examples/memory`。模型有四个初值为零的存储单元，每个单元两位。第 0 帧读不到非零值。第 0 帧写入非零数据后，第 1 帧读取同一地址就能触发 `bad`。示例将求得的反例写为 BTOR2 `sat` witness，再读回并逐帧比较，确认第 0 个性质在第 1 帧命中。最后只翻转读地址的一位，读取未写过的单元。此时 `bad` 为假，重放和见证写出都应拒绝该轨迹。外部 SAT 赋值解码后也执行同一组检查。

## 数据与 API

### 具体执行和类型

- `parse(text)` / `parse(text, limits=limits)`（`limits` 可由 `@moonbtor.ParseLimits::default()` 创建）做语法、引用、位宽及 sort 检查，错误返回包含行号的 Diagnostic。
- `typed_state_ports()` / `typed_input_ports()` 返回位宽、索引位宽、原节点 ID 和名称。普通位向量的 `index_width=0`。
- `TypedFrame { state, inputs }` 中每个端口是一组低位优先 `Array[Bool]`；数组按无符号地址从小到大连接各元素，每元素低位在前。**完整表示全部地址，不抽样、不哈希近似。**
- `observe_typed(frame)` 返回 outputs、next_state、bad、constraints_hold、fair 和 justice；`step_typed(frame, next_inputs, free_next)` 做同步更新。
- 缺少 init 的状态初值非确定，缺少 next 的状态后继非确定，不擅自假设零或保持。`free_next` 为无 next 状态依次指定后继。
- 兼容 API `Frame` / `observe` / `step` / `check` / `Trace` 只接受**整个模型非数组且位宽不超过 64**，超出返回错误而非截断。`check_typed`、`TypedTrace` 支持数组和宽位向量。

### 有界安全及外部求解

`model.query(depth)` 构建有限安全查询，`query.formula().to_dimacs()` 导出 CNF，`formula.parse_assignment(text)` 读取外部 SAT 输出，`query.decode_typed(bits)` 先检查所有 CNF 子句，再独立重放 init、next、constraint 和末帧 bad。`query.literals(frame, node_id)` 返回指定节点低位优先 literals 的副本。

SAT 文本必须包含一行 `s SATISFIABLE` 和以 `0` 结束的 `v` 赋值，每个变量恰好出现一次；部分/重复/越界赋值、UNKNOWN、UNSAT 都不是可解码反例。`tools/external_roundtrip.py` 是小实例独立枚举流程，不是工业求解器。

`check_typed(depth)` 使用内置有预算 DPLL。预算耗尽返回 Unknown，不冒充 UNSAT；大模型建议导出外部求解，但构建 CNF 同样有上限。

### fair / justice

`lasso_query(depth, loop_start, justice_index=Some(0))` 要求末帧状态等于指定循环起始帧，循环区间 `[loop_start, depth)` 内每个 fair 及所选 justice 组的每项目标至少出现一次。`decode_typed` / `replay_typed` 验证闭环条件。

**它寻找满足公平与 justice 条件的有限闭环，不是寻找 justice 违反，不是通用 LTL 或无界活性证明。** 含 fair/justice 的模型必须显式选择该接口，普通安全 `query`、`check` 和 `check_typed` 均返回 `Err`，避免悄悄丢弃条件。

### 轨迹格式

`Model::read_witness(text)` 读取 BTOR2 `sat` 见证，按零基序号解析 `b`/`j` 声明、`#` 状态帧、`@` 输入帧、二进制值和单层数组索引，并复核初值、同步转移、约束、bad 命中及 justice/fair lasso。`Model::write_witness(trace)` 为可重放的有限 bad 轨迹或 justice lasso 写出对应文本。省略的自由值以零补全，不会搜索缺失赋值；读取时也接受 `[*]` 数组默认值扩展（不属于基本索引语法，不能假设所有工具都接受）。嵌套数组可执行和编码，但单层 `[index] value` 记录不能表示嵌套端口；需要读写此类端口记录时会明确报错。

标准见证可包含 `@0` 至 `@64`。带 justice 的见证隐含一条闭合边；转成 `TypedTrace` 时需在末尾追加循环起点帧。重放和写出允许这一个额外闭合帧，写出时会省略它。`lasso_query` 的搜索上限仍为 64 步。

从 0.3.4 起，使用 `trace.try_to_json_string()` 导出轨迹，返回 `Result[String, Diagnostic]`，导出前检查属性序号、1 至 65 帧、每帧每类端口至多 10000 项及 1000000 字符上限。超出范围请保留原轨迹，或在模型支持时使用标准见证。旧的 `trace.to_json_string()` 是兼容用的未检查编码器，仅用于已确认符合格式上限的数据。

`try_to_json_string()` / `parse_trace()` 使用项目的 JSON schema v1，仅支持非数组、至多 64 位的无符号标量。端口值是十进制字符串；`version` 必须精确等于 1，`bad_index` 必须是 0 至 10000 的整数，重放时还会核对属性是否存在。`1.0` 或 `10e-1` 与 1 等价，`1.00000000000000001` 不能靠浮点舍入成为 1。标量 `replay` 与有限 `replay_typed` 都拒绝含 fair 或 justice 的模型，请改用 `lasso_query` 和闭环轨迹。JSON 轨迹不替代 BTOR2 witness。

## 标准语义与运行边界

非嵌套数组 sort、读/写、数组 ite/eq/neq、数组 init/next；标准模算术、比较、移位、拼接/切片/扩展、旋转、除余及全部溢出谓词均有具体执行和 CNF 实现。除零、带符号最小值溢出、srem 与 smod 符号差异按 SMT 位向量语义处理。

模型中的分号在行首或空白后开始注释。例如，`2 input 1 bus;ready ; 输入端口` 的端口名是 `bus;ready`。节点编号、引用、位宽等结构字段不能补前导零，`const 1 0001` 这样的位串仍按声明位宽解析。模型与见证都按实际行计数：LF 和 CRLF 不计入行长，末尾一个换行符不会额外消耗一行；空行和注释行仍占预算。

默认解析位宽上限 4096，行长 16384；查询、重放和见证按全部帧累计节点展开位数（至多 1000000 位）与运算量（至多 20000000 工作单位）。比较、归约和溢出检测按操作数宽度计费，乘法溢出检测按双倍操作数位宽估算。符号查询还计入数组读的完整展开宽度和实际执行的移位、旋转选择层；`observe_typed` 返回的输出副本另限合计 1000000 位，`step_typed` 只生成下一帧，不复制这些输出。另有节点、CNF、深度、DPLL 与 witness 文本/帧预算。大地址域/大乘除模型可解析但在执行或构建时明确拒绝。它们是资源保护，不是可求解规模承诺。浮点和无界证明尚未实现。详见[兼容矩阵](docs/compatibility.md)与[架构](docs/architecture.md)。

## 开发与验收

```sh
python tools/generate_oracles.py
python tools/generate_standard_oracles.py
moon info
moon fmt
moon fmt --check
moon check --deny-warn
moon build --deny-warn
moon test --deny-warn
moon test --target js --deny-warn
moon test --enable-coverage --deny-warn
moon coverage report -- -f summary
```

新增标准算子覆盖 1876 组独立 Python 数值样本，14 类算子、1/3/32/64 位；其中 952 组 1/3 位样本额外验证正确 CNF 可满足、错误结果不可满足和 typed 重放。32/64 位样本仅做具体值对照，不能混称全量符号验证。保留旧版算术、枚举可达性及对抗输入回归。

可选开发互通检查（Z3 不进入运行包）：

```sh
python -m pip install z3-solver==4.15.4.0
python tools/z3_interop.py js
python tools/upstream_compat.py PRIVATE_EVIDENCE_DIRECTORY
```

Z3 脚本独立核对全部 1876 组预期值，并实际完成存储器 CNF→Z3→typed 解码→重放。PRIVATE_EVIDENCE_DIRECTORY 须替换为仓库外路径。上游脚本固定 btor2tools 提交，仅检查上游例子解析，不等同完整求解兼容。测试层次与限制见[验证说明](docs/validation.md)。

## 许可证、参考与 AI

本项目采用 [MIT](LICENSE)。BTOR2 格式参考 [Boolector/btor2tools](https://github.com/Boolector/btor2tools)，位向量运算参考 [SMT-LIB FixedSizeBitVectors](https://smt-lib.org/theories-FixedSizeBitVectors.shtml)。未复制上游解析器或 SAT 实现；上游模型只在仓库外用于互通验证，其许可单独保留。实现与测试由 AI 辅助编写，技术责任和验证记录归本项目；来源及范围见 [NOTICE.md](NOTICE.md)。
