# Kite 规划

自用的安卓代理 App. 内核用 sing-box, 界面参考 [Bettbox](https://github.com/appshubcc/Bettbox).

## 背景

- 只在安卓上用, 节点全部自建并通过自建订阅下发, 协议为 Hysteria2 和 VLESS, 需要支持 gecko 混淆 (Hysteria 2.9.2 新增的实验性混淆, 会把 QUIC 握手包切碎).
- 现成的 App 里, Husi 和 Hiddify 的内核支持 gecko, 但界面不满意, 所以自己做.
- Bettbox: Flutter + mihomo 内核, GPL-3.0, 目录结构与 FlClash 一致 (`core/` `plugins/` `services/` `setup.dart`), 安卓端自带 VPN 插件.
- sing-box 也是 GPL-3.0, 所以 Kite 从 0.2.0 起连同源码以 GPL-3.0 公开.

## 已定的决定

- **框架: Flutter.** 原因是想做出 Bettbox 那样的界面: 同一技术栈可以直接参考甚至搬用它的布局, 动画和组件代码, 安卓端的 VPN 插件也可以借用, 只把 mihomo 换成 sing-box.
- **内核: sing-box 的 libbox.** 用 gomobile 从 sing-box 源码编出 AAR. 版本固定在 1.14 及以上的稳定版 (gecko 从 1.14 开始支持), 不自动跟随最新版.
  - 编译选项至少包括 `with_quic` (缺少它 Hysteria2 无法运行), `with_utls`, `with_gvisor`, `with_clash_api`. 具体以届时 sing-box 仓库里 libbox 的构建脚本为准, 先核实再用.
  - 接法参考 sing-box 官方安卓客户端 [SFA](https://github.com/SagerNet/sing-box-for-android).
- **界面控制走 clash_api.** sing-box 的 `clash_api` 与 Clash 接口兼容，负责节点切换、模式切换、测延迟、活动连接和日志。只监听 `127.0.0.1`，并设置 secret。节点分组变化和代理流量来自 libbox 事件。

## 路线 (2026-12-26 已定: 路线 1)

候选:

1. 新建 Flutter 项目, 按需搬用 Bettbox 的组件和安卓 VPN 插件.
2. Fork Bettbox, 把 `core/` 里的 mihomo 换成 libbox, 再删掉用不到的功能.

选路线 1. 读 Bettbox (commit fcc1df4) 的结论:

- 界面和 mihomo 耦合深: `lib/` 351 个自写 Dart 文件中 104 个引用 mihomo 的模型 (Clash 配置, 代理组, 订阅 Profile), `views/` 98 个中 71 个.
- 界面不走 clash_api, 而是经自写的 Go 桥 (`core/`) + JNI 调内核, 约 60 个专用方法, 换内核等于重写这一层.
- 安卓 VPN 插件围绕 mihomo 的 `startTun(fd, ...)` 写; libbox 由内核通过 `PlatformInterface.openTun` 回调安卓, 因此 VPN 部分改为参照 SFA.
- `lib/widgets/` 58 个组件中 32 个是纯界面, 可直接搬用.

## 第一版范围

1. **节点管理**: 手动添加和编辑 Hysteria2 节点 (含 gecko 混淆及其 `min_packet_size` / `max_packet_size`); 导入 `hysteria2://` 和 `vless://` 分享链接; 粘贴 sing-box 原始 JSON. 不做 Clash YAML 转换.
   - vless 只支持自建节点实际使用的 TLS + WebSocket, 其他组合直接报错.
   - 自建订阅: 内容为 base64 编码的链接列表, 添加时下载一次, 之后手动刷新. 不支持的链接跳过并提示条数.
   - 导入和编辑共用字段检查，保存前由 libbox 检查候选配置。新输入错误时保留原数据。遇到旧版留下的坏节点，可以在 JSON 编辑页修复或删除，整份配置可用后再替换启动配置。暂不重写节点之间的 tag 引用。Kite 的 direct 没有额外拨号参数，运行和测速配置省略节点的 `detour: "direct"`，原始 JSON 保留。
2. **配置生成**: 按模板生成 sing-box 配置.
   - 入站: tun.
   - 出站: 各节点 + selector + urltest + direct.
   - 分流: `rule_set` (geosite-cn, geoip-cn 的 `.srs`, 随安装包附带, 用 `scripts/update_rule_sets.sh` 更新). 新版已不再使用旧的 geosite 数据库.
   - 自己指定的规则: 某个网址 (含子域名) 或 IP 走代理还是直连. 只在规则模式下生效, 优先于局域网和国内的默认分流, DNS 跟着去向走. 不做正则, 端口, 规则集订阅和单独指定节点.
   - 拦截广告: 默认关闭, 用随安装包附带的 geosite-category-ads-all. 只在规则模式下生效, 排在自己指定的规则之后, 误拦时加一条规则即可放行.
   - DNS: 使用 1.12 之后的新写法. 网上很多教程仍是旧格式, 一律以官方文档为准.
3. **连接与断开**: VpnService + 前台服务通知。通知显示当前节点和代理上下行网速，可直接断开。熄屏暂停每秒一次的界面刷新，继续接收连接事件以累计流量。
4. **模式切换**: 规则, 全局, 直连.
5. **节点切换与测延迟**: 通过 clash_api. 连接中切模式或选节点不重载内核，手动换节点时中断旧节点的连接。自动组的实际节点 ID 通过 libbox 分组事件同步。未连接时测延迟和出口 IP 会临时启动一个不带 tun 的内核, 测完就关, 不开启 VPN. 同一份节点配置可以共用测试内核。显式依赖远程 DNS 的节点需要连接后再测。
   - 自动选择时，若有备用节点，亮屏期间新发起的 DNS 请求、代理 TCP 或可识别的 QUIC 连接持续 3 秒没有代理下行，额外触发一次内核组测速，由内核选节点。重复失败不会连续触发，收到代理数据、节点切换或空闲 30 秒后才开始新一轮。熄屏、手选、直连模式不额外探测。内核原有定时检测保持不变。
   **测出口 IP**: 内核在 `127.0.0.1:9798` 开一个带密码的 mixed 入站, 按用户名 (节点 id) 路由到对应节点; App 经它访问 `https://1.1.1.1/cdn-cgi/trace`, 显示网站看到的 IPv4 地址和国家代码. 只在点按时测.
6. **界面**: 分三页。首页显示连接、当前节点、模式和代理流量。配置页管理订阅和节点。设置包含分应用代理、规则、外观（跟随系统、浅色、深色）、通用（开机后自动连接、打开时自动连接、从最近任务中隐藏、添加控制中心开关）、流量去向、日志和关于（App 与内核版本）。
   - 首页网速、曲线、累计值和通知网速都只统计通过代理节点转发的 TUN 流量，排除直连及查出口 IP 的本机入站。VPN 服务按连接事件计数，重载和重开界面保留累计值，断开后归零。流量去向页仍列出直连。
   - 设置 → 关于 → 检查更新。只在点按时访问 GitHub Releases，比较最新正式版和当前版本。发现新版后，设置页显示版本号，点“查看新版本”打开发布页。应用内不下载或安装 APK。
7. **分应用代理**: 全部, 仅选中, 排除选中三种, 通过 tun 的 `include_package` / `exclude_package` 实现.
8. **快捷设置磁贴** (界面上叫控制中心开关): 不打开 App 直接启停, 连接后显示当前节点. 用保存在本机的配置启动, 节点, 分应用名单, 规则和广告拦截变动时同步更新; 没有节点或未授权 VPN 时打开 App.
   - 从 0.1.0 覆盖升级，首次打开 App 或直接通过磁贴启动时，迁移至安装包内的规则并补齐节点名称。启停途中改动的设置在服务稳定后一起生效。删除最后一个节点会清除启动配置并断开。
9. **日志**: 从设置页进入, 通过 clash_api `/logs` 实时显示, 可按级别筛选. 只在页面打开时读取, 保留最近 500 条. 内核没启动时没有日志, 启动失败的原因看连接失败的提示.
10. **流量去向**: 从设置页进入, 每 0.2 秒读一次 clash_api `/connections` (内核只列还连着的连接, 读得太慢会漏掉短连接), 列出每个网址走的哪个节点或直连的原因. 同一网址同一去向合成一行, 流量累加. 只在页面打开时读取, 断开后清空.
11. **备份和恢复**：在设置的通用页通过系统文件选择器导出、读取 `kite-backup-YYYY-MM-DD.json`。文件为明文，含节点密码和订阅凭据，限 8 MiB。包含节点、订阅、选中项、模式、分应用范围和名单、规则、广告拦截、外观、开机连接、打开时连接、最近任务隐藏。不迁移本机控制密钥、VPN 和通知权限、日志、缓存、测速和流量。先预览，确认后检查整份配置并整体替换。内容错误时保留原数据，选中节点已不存在时改为自动。连接中至多重载一次，恢复空节点列表会断开。

## 之后的版本

规则集自动更新.

## 约定

- 分享链接解析, 配置生成等含分支和解析逻辑的代码, 配单元测试.
- 签名用的 keystore 只放本地, 不提交 (已写入 `.gitignore`).
- 界面遵循全局 CLAUDE.md 里的 UI 规则: 3 个种子色推导配色, 不用默认蓝色高亮, 下拉菜单自绘等.
- 服务端 (Hysteria 2.9.2+, 开启 gecko) 不在本项目范围内.

## 本机环境 (2026-12-26 已装好)

- Go, Flutter 3.50.1, openjdk@17, android-commandlinetools: Homebrew.
- Android SDK (`~/Library/Android/sdk`): platform-tools, platforms;android-36, build-tools;36.0.0, emulator, 系统镜像 android-36 default arm64-v8a. NDK 28.0.13004108 (编 libbox 用, 手动解压安装), 28.2.13676358 (编 App 用, Gradle 自动安装).
- gomobile / gobind v0.1.13 (SagerNet), 在 `~/go/bin`.
- 模拟器 AVD 名为 `kite` (Android 16, arm64).

## 第一个里程碑

搭好项目骨架, 编出 libbox 并接入 App, 用一个 Hysteria2 节点跑通连接 (节点在 App 里粘贴分享链接添加, 不写进代码). 跑通后再按第一版范围推进.
