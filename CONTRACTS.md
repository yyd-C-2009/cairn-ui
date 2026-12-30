# R0 最小边界

contracts/types.mbt 为共享类型与四个 trait 的准确定义。import { "yyd-C-2009/cairn-ui/contracts" @c }。mocks/mock.mbt 提供单行伪测量、空事件源、最小布局、空渲染器及帧样例。其余接口由模块提供独立适配入口，写入报告，R2 再决定组合。不要推定完整 ABI 已实现。

左上原点，向右向下，DIP，矩形左闭右开、上闭下开，宽高非负，空矩形不命中。scale = dpi / 96，仅后端转物理像素。颜色 UInt 为直通 sRGB 0xAARRGGBB，后端转预乘 BGRA。绘制按数组顺序，偏移累加、裁剪取交，栈按类型匹配。Text 第三参数为字号 DIP，Measure 后两个参数为字号、最大宽度。Wheel 向上为正，120 单位为一格。时间用单调微秒，帧序号递增。

NodeId 正整数，0 表示无目标。ResourceId 的 slot 与 generation 必须同时匹配。快照发布前深复制数组，发布后不可变，此约束由生产者保证。UI 树仅主线程修改，渲染线程持有 GPU 资源。跨线程禁止传 MoonBit GC 指针。FFI 用固定宽度整数和不透明句柄，字符串 UTF-8 加字节长度，创建方提供配对释放，借入句柄仅本次调用有效。A01 暴露借用 HWND，A02 暴露借用 ID3D11Device* 与 IDXGISwapChain1*，A03/A05 持有时自行 AddRef/Release。HRESULT 保留错误码和阶段。不得把模拟结果当硬件验收。
