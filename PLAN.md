# Kite 规划

自用的安卓代理 App. 内核用 sing-box, 界面参考 [Bettbox](https://github.com/appshubcc/Bettbox).

## 背景

- 只在安卓上用, 节点全部自建, 协议为 Hysteria2, 需要支持 gecko 混淆 (Hysteria 2.9.2 新增的实验性混淆, 会把 QUIC 握手包切碎).
- 现成的 App 里, Husi 和 Hiddify 的内核支持 gecko, 但界面不满意, 所以自己做.
- Bettbox: Flutter + mihomo 内核, GPL-3.0, 目录结构与 FlClash 一致 (`core/` `plugins/` `services/` `setup.dart`), 安卓端自带 VPN 插件.
- sing-box 也是 GPL-3.0. 自用随意; 如果以后公开发布, 需要连同源码一起以 GPL-3.0 公开.

## 已定的决定

- **框架: Flutter.** 原因是想做出 Bettbox 那样的界面: 同一技术栈可以直接参考甚至搬用它的布局, 动画和组件代码, 安卓端的 VPN 插件也可以借用, 只把 mihomo 换成 sing-box.
- **内核: sing-box 的 libbox.** 用 gomobile 从 sing-box 源码编出 AAR. 版本固定在 1.14 及以上的稳定版 (gecko 从 1.14 开始支持), 不自动跟随最新版.
  - 编译选项至少包括 `with_quic` (缺少它 Hysteria2 无法运行), `with_utls`, `with_gvisor`, `with_clash_api`. 具体以届时 sing-box 仓库里 libbox 的构建脚本为准, 先核实再用.
  - 接法参考 sing-box 官方安卓客户端 [SFA](https://github.com/SagerNet/sing-box-for-android).
- **界面控制走 clash_api.** sing-box 的 `clash_api` 与 Clash 接口兼容, 节点切换, 测延迟, 实时流量都通过它完成. 只监听 `127.0.0.1`, 并设置 secret.

## 第一步要先查清的

Bettbox 的界面层和 mihomo 耦合有多深, 目前是根据目录结构推断的, 尚未读代码确认. 动工前先读它的 `lib/` 和 `core/`, 在两条路线里选一条, 并说明理由:

1. 新建 Flutter 项目, 按需搬用 Bettbox 的组件和安卓 VPN 插件.
2. Fork Bettbox, 把 `core/` 里的 mihomo 换成 libbox, 再删掉用不到的功能.

## 第一版范围

1. **节点管理**: 手动添加和编辑 Hysteria2 节点 (含 gecko 混淆及其 `min_packet_size` / `max_packet_size`); 导入 `hysteria2://` 分享链接; 粘贴 sing-box 原始 JSON. 不做机场订阅和 Clash YAML 转换.
2. **配置生成**: 按模板生成 sing-box 配置.
   - 入站: tun.
   - 出站: 各节点 + selector + urltest + direct.
   - 分流: `rule_set` (geosite-cn, geoip-cn 的 `.srs`, 远程拉取). 新版已不再使用旧的 geosite 数据库.
   - DNS: 使用 1.12 之后的新写法. 网上很多教程仍是旧格式, 一律以官方文档为准.
3. **连接与断开**: VpnService + 前台服务通知.
4. **模式切换**: 规则, 全局, 直连.
5. **节点切换与测延迟**: 通过 clash_api.
6. **首页**: 当前节点, 实时上下行速度 (clash_api `/traffic`).

## 之后的版本

连接列表, 日志, 分应用代理 (tun 的 `include_package` / `exclude_package`), 快捷设置磁贴, 规则集自动更新, 主题.

## 约定

- 分享链接解析, 配置生成等含分支和解析逻辑的代码, 配单元测试.
- 签名用的 keystore 只放本地, 不提交 (已写入 `.gitignore`).
- 界面遵循全局 CLAUDE.md 里的 UI 规则: 3 个种子色推导配色, 不用默认蓝色高亮, 下拉菜单自绘等.
- 服务端 (Hysteria 2.9.2+, 开启 gecko) 不在本项目范围内.

## 本机环境 (2026-12-26 检查)

已有: Go (Homebrew). 缺少: Flutter, Android SDK / Android Studio, JDK, gomobile, adb.
安装前先征得同意, 尤其是 JDK (全局规则要求先问).

## 第一个里程碑

搭好项目骨架, 编出 libbox 并接入 App, 用一个写死的 Hysteria2 节点跑通连接. 跑通后再按第一版范围推进.
