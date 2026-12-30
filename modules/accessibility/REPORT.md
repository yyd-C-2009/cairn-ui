# D03 无障碍支持报告

- 模块：`modules/accessibility`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED（语义树/生命周期模型已验证；真实 UI Automation COM 服务端未实机接入）。
- 公开接口：`AriaRole`、`SemanticNode`、`AccessibilityEventKind`、`AccessibilityEvent`、`ProviderStats`、`AccessibilityModel`（`add_node`/`query_node`/`set_name`/`remove_node`/`set_focus`/`invoke`/`close`/`provider_create`/`provider_add_ref`/`provider_release`/`events`/`stats`）。
- 模拟输入：按钮/文本节点、Invoke 模式、焦点/名称/删除/关闭事件、100 次创建查询释放循环、错误线程与关闭后迟到调用。
- 已验证：节点属性与模式查询；不可聚焦/无模式节点拒绝；名称变更事件与调用返回最新名称；删除节点后查询失效；焦点转移与移除事件；引用计数 create/add_ref/release 平衡到 0；错误线程调用拒绝并计数；关闭后查询/create 返回失败并计晚到调用；无死锁标记。
- 复现：`moon test --target native modules/accessibility`、`--release`。
- 复杂度：节点查询/增删 O(n)（树规模小；R4 可改索引）；引用计数 O(1)。
- 资源释放：模型引用计数归零；无真实 COM 接口。
- 未测项/缺口：未实现 `IRawElementProviderSimple`/`Fragment`/`Root` COM 接口与 `UiaReturnRawElementProvider`/`WM_GETOBJECT`，未注册 UIA 提供程序，未用真实 UIA 客户端在独立宿主查询；无 CRASH/COM 计数实机证据。该部分留待 R4/R6 并明确未验。
- R4 接入要求：由父窗口响应 `WM_GETOBJECT` 并返回实现上述接口的 COM 对象（AddRef/Release 严格映射 `provider_*`，仅 UI 线程访问）；语义树更新转化为 UIA 属性/结构事件；关闭窗口前先标记 closed 并释放所有提供程序引用。
