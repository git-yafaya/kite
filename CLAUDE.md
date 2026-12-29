# Kite

自用的安卓代理 App: Flutter 界面 + sing-box (libbox) 内核, 节点为自建 Hysteria2 (含 gecko 混淆). 范围, 已定决定和里程碑以 [PLAN.md](PLAN.md) 为准, 本文件只写工作规则和工程约定.

## 工作规则

- **禁止防御性编程.** 不为不会发生的情况写兜底, 空值保护, 重试, 宽泛的 try/catch. 只在信任边界校验: 用户输入, 分享链接, 粘贴的 JSON, 网络响应, 内核返回. 其余地方出错就让它直接暴露, 带上下文抛出.
- **禁止防御性假设.** 不预设 "万一以后要...", 不加没人要的配置项, 扩展点, 兼容层. 结论以读到的代码, 官方文档, 实际运行结果为准, 不凭记忆或推测.
- **禁止防御性提问.** 能从 PLAN.md, 代码, 文档查到的, 或有明显合理默认值的, 直接做, 在回复里说一句用了什么. 只有真正影响结果, 又无法自行判断的才问.
- **说完先自审.** 给出结论, 方案或代码后, 逐条核对依据 (数字, 路径, 版本, 命令是否真实, 推理是否成立), 发现错误当场改正再交付, 不默认自己说的就是对的.
- **解耦, 模块化, 分类清楚.** 一个模块只做一件事, 模块之间通过明确的接口交互, 不互相读写内部状态. 文件按职责归类 (见下方目录约定), 新代码放进对应的类别, 不往无关文件里塞.

## 路线

走路线 1: 新建 Flutter 项目, 按需搬 Bettbox 的纯界面组件 (不碰内核和全局状态的那部分 `lib/widgets/`), 安卓端 VPN 照 sing-box 官方客户端 SFA 写. 不 fork Bettbox: 它的界面通过自写的 Go/JNI 桥和 mihomo 深度绑定, 配置模型是 Clash YAML, 搬过来大半要重写.

## 目录约定 (动工时按此建立)

| 位置 | 职责 |
|---|---|
| `lib/config/` | 节点模型, `hysteria2://` 解析, sing-box 配置生成. 纯 Dart, 不依赖 Flutter 和平台, 配单元测试 |
| `lib/core/` | 和内核通信: clash_api 客户端 (HTTP), 启停 VPN 的平台通道; 读取已安装应用的平台通道; 系统集成的平台通道 |
| `lib/ui/` | 页面, 组件, 主题. 只通过状态层拿数据, 不直接调 `core/` |
| `android/app/src/main/kotlin/.../vpn/` | VpnService, 前台通知, libbox `PlatformInterface` 实现 |
| `android/app/src/main/kotlin/.../apps/` | 读取已安装应用的列表和图标 |
| `android/app/src/main/kotlin/.../system/` | 系统集成: 开机启动开关, 从最近任务隐藏, 添加控制中心开关 |
| `scripts/` | 编译 libbox, 更新分流名单 (`update_rule_sets.sh`, 发新版前运行) |
| `design/index.html` | 界面的 HTML 稿, 单文件, 双击即可打开. 改界面先改这里, 定稿后再搬到 `lib/ui/`. 只放假数据 |

依赖方向: `ui -> 状态 -> core / config`, 反向不允许.

## 内核 (libbox)

- 版本固定 sing-box **v1.14.12**, 升级要手动改并验证 gecko 仍可用.
- 用官方脚本 `go run ./cmd/internal/build_libbox -target android` 编译, 标签不自行删改. 脚本要求 JDK 17, NDK `28.0.13004108`, SagerNet gomobile `v0.1.13`.
- 产物 `libbox.aar` 放 `android/app/libs/`, 不提交 (已在 `.gitignore`).
- gecko 配置写法: 出站 `obfs` 里 `"type": "gecko"`, 字段 `password`, `min_packet_size`, `max_packet_size`.

## 构建环境

- `JAVA_HOME` 指向 Homebrew 的 openjdk@17, 只在构建时设置, 不改系统默认 Java.
- Android SDK 在 `~/Library/Android/sdk`, 用 `sdkmanager` 管理.
- 只编 arm64: `flutter build apk --target-platform android-arm64`. 本机没装 Rosetta, Flutter 的 32 位 gen_snapshot 只有 x64 版, 不指定会卡住; 真机和 Apple Silicon 上的模拟器都是 arm64.
- 正式包用 `android/key.properties` 和 `android/app/kite-release.jks` 签名, 两者都不提交, 不要重新生成或删除. 调试包用的是调试签名, 两种包不能互相覆盖安装.
- 不要跑 `flutter doctor`: 同样会卡在 x64 的 gen_snapshot 上.
- minSdk 31: 默认网络监听用 `registerBestMatchingNetworkCallback`, 需要 Android 12.

## 模拟器测试

- AVD 名为 `kite`. 不要在 VPN 连着时覆盖安装 App: 模拟器里 App 的网络会坏掉 (连接一直卡在 SYN_SENT), 要重启模拟器才能恢复. 先断开再 `adb install -r`.
- 模拟器的流量经过 Mac 上的 Clash 再出去, 所以延迟比真机高, 而且 hysteria2 的端口跳跃 (mport) 在模拟器里连不上 (经 Clash 转到同一台服务器时, 服务器的端口转发规则不生效). 这两项要在真机上验证.
