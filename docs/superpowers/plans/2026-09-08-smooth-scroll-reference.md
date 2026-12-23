# 鼠标平滑滚动参考对齐

参考：桌面 MouseSR.app 1.0.7 (33)，arm64 静态反汇编。

| 路径 | 地址 | 行为 |
| --- | --- | --- |
| 弹簧输入 | `0x10000737c` | 静止判定为位移 < 0.025、速度 < 0.05；起步速度为 `0.35 * (2 / max(response, 0.01)) * (target - position)` |
| 弹簧积分 | `0x100007420` | 临界阻尼解析式；帧间隔限制为 1/240 至 1/30 秒；`omega = 2 / max(response, 0.01)` |
| 频率滤波 | `0x10002e8ec` | 220 ms 间隔或反向时重置；指数平滑时间常数 55 ms |
| 加速 | `0x10000d268` | `t = clamp((rate - 10) / 40, 0, 1)`；增益 `1 + acceleration * t*t*(3 - 2*t)` |
| 反向 | `0x10000d73c` | 非零轴目标改为当前位置加新位移，保留当前速度 |
| 输入位移 | `0x100014e3c` | 优先行增量，其次像素/36、定点行增量、raw、accelerated；保留幅度 |
| 输出 | `0x10000f48c` | 像素余数累积；旧式行增量独立按 10 像素/行累积；定点行字段为像素/10；清零 raw/accelerated 和 phase |
| 尾部 | `0x10000f414` | 无新输入时，输出间隔超过 `max(3*frameInterval, 1/30)` 取消尾部 |

SnapClick 继续支持 macOS 13，使用 CVDisplayLink；逐帧计算与输出在专用队列运行，设置和 AppKit 窗口查询保留在主线程，通过锁同步运动状态。自身工具与 Dock 的放行规则保留。

- [x] 核对参考公式、调用方与输入输出字段。
- [x] 对齐弹簧、频率滤波、加速、反向和像素/行输出。
- [x] 检查参考起步数值、速度连续性、刷新率、停止和反向行为。
- [x] 构建与核验最终签名 app。

最小距离 1px 在自然结束时补足最终像素余数，避免整个单格输入被截断。针对性检查与签名 Release 构建通过。`dist/SnapClick.app` 为 arm64 / x86_64 通用程序，deep strict 签名验证通过，主程序及 Finder 扩展均为团队 `HQ6YY6QF8H`。

检查命令：`swiftc -parse-as-library SnapClick/Core/SmoothScrollMotion.swift scripts/test_smooth_scroll.swift -o /tmp/snapclick-smooth-scroll-check && /tmp/snapclick-smooth-scroll-check`。
