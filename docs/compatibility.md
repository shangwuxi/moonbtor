# BTOR2 兼容矩阵（0.3.6）

目标是对齐常用 BTOR2 标准语义与模型工作流，而非以自定义子集作为最终项目终点。以下描述当前版本，不将目标能力冒充完成。

|输入/运算族|解析和类型检查|具体执行|CNF 与重放|
|---|---|---|---|
|bitvec、嵌套 array sort|支持|支持，完整有限域递归展平|支持，受总位数预算限制|
|input/state/output、init/next/constraint/bad|支持|同步、未约束状态非确定|支持|
|const/constd/consth、zero/one/ones、负引用|支持|任意受限位宽|支持|
|not/neg/inc/dec、redand/redor/redxor|支持|支持|支持|
|and/or/xor/xnor/nand/nor、iff/implies|支持|支持|支持|
|add/sub/mul、udiv/urem/sdiv/srem/smod|支持|支持标准边界语义|支持|
|eq/neq、ult/ulte/ugt/ugte、slt/slte/sgt/sgte|支持|支持|支持|
|sll/srl/sra、rol/ror、slice/concat/uext/sext|支持|支持|支持|
|uaddo/saddo/usubo/ssubo/umulo/smulo/sdivo|支持|支持|支持|
|数组 read/write、ite、eq/neq、元素常量初始化|支持|支持完整有限地址域，包括嵌套值|支持，受总位数/工作预算限制|
|fair/justice|支持|可观测每项目标|显式 lasso 查询及 typed 重放|
|标准 BTOR2 `sat` witness（标量和单层数组端口）|读取并验证 `b`/`j`、帧、约束及声明|`read_witness` 返回已验证帧；`write_witness` 写出有限反例/lasso|省略自由值按零补全；稀疏数组零默认；支持 `[*]`|
|嵌套数组端口的标准 witness 记录|标准单层 `[index] value` 语法无法表示|明确拒绝端口记录|模型本身仍可执行；可序列化格式当前不支持此形状|
|本项目 JSON Trace schema v1|非 BTOR2 witness|仅非数组、<=64 位标量|与标准 witness 分开|
|无界安全/活性证明|非文件解析问题|未实现|只支持有界安全和满足条件的闭环|

## 输入边界

- 模型符号中的分号作为名称的一部分保留。行首或空白后的分号才引入注释。此规则不改变 DIMACS 或见证的分词方式。
- 模型的 ID、引用（含负引用）、位宽、切片上下界、扩展量和 justice 项数不允许多位前导零。允许为零的参数仍可写成 `0`。常量按各自进制和位宽校验。与 btor2tools 一致，十进制 `-0` 需要至少两位；一位可写 `0`、`1` 或 `-1`。
- 模型默认最多 20000 行，见证读写均最多 200000 行，写出时计入 `sat`、属性、终止符及每个显式帧的两行节标记。按 LF 或 CRLF 划分，行长不含换行符，空行、注释和行内空白不免计。原文总长度上限仍计入所有换行符。
- `max_nodes` 限制值节点数。`justice` 内重复引用不额外消耗节点。首次使用负引用会创建一个取反节点，重复使用会复用它；超限报告首次超限的引用行。

## 精确语义

位向量模 2^w。无符号除零得全一，余数为被除数；带符号除零遵循符号规则。最小带符号值除 -1 回绕并由 sdivo 报溢出。srem 跟随被除数符号，smod 跟随除数符号；除数为零时保留被除数。旋转量对位宽取模。

数组完整展平：地址 0、1、…，每格低位在前，读写使用全部地址位。相等比较所有元素。数组 init 可以引用同 sort 数组，或使用元素 sort 的真实常量填充所有地址。普通 input 不能作为初始化来源。init/next 需引用已声明节点，排序和类型错误带行号返回。

fair/justice 闭环满足条件而非违反条件；循环区间不重复计算末帧。对包含公平条件的模型，普通安全查询 `query`、`check`、`check_typed` 均返回 `Err`，不把选错接口当成预算不足的 `Unknown`。缺少 init/next 保持标准非确定语义。

## 资源与接口限制

默认 max_width=4096、max_line_length=16384。查询、轨迹重放和见证按所有帧累计展开的节点位数（最多 1000000 位）和运算量（最多 20000000 单位），`umulo` / `smulo` 按加宽后的操作数计费。`observe_typed` 的输出副本另限 1000000 位，重复输出分别计数。`step_typed` 不需要这些副本。ParseLimits 和 Limits 另限制文本、节点、CNF 和求解工作；检查深度限于 0 至 64 步。达到保护阈值即返回 Diagnostic 或 Unknown，不返回伪造结果。

标准 justice 见证最多显式写出 65 帧，重放时另加一帧闭环状态，计入预算；这不扩大 `lasso_query` 的 64 步搜索上限。JSON v1 最多 65 帧，属性序号为 0 至 10000。当前源码新增 `try_to_json_string()` 检查格式与长度，不能代替模型重放。

旧 UInt64 API 仅用于整个模型非数组且 <=64 位。宽位向量/数组使用 TypedFrame、check_typed、decode_typed、replay_typed。标准 witness 读写仅能表示标量和单层数组端口；嵌套数组端口不能用标准行格式表示。省略状态/输入由确定性零补全，不进行 SAT 存在性补全。超大模型资源拒绝不等于语义近似，也不把 4096 位解析说成 4096 位乘法可解。
