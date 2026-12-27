<div align="center">

<img src="docs/icon.svg" width="96" alt="Kite 图标">

# Kite

中文 | [English](README_en.md) | [更新公告](NOTICE.md)

[![版本](https://img.shields.io/github/v/release/git-yafaya/kite?label=版本)](https://github.com/git-yafaya/kite/releases/latest) [![许可证](https://img.shields.io/badge/许可证-GPL--3.0-2A6B7C)](LICENSE) ![运行平台](https://img.shields.io/badge/Android-12%2B%20arm64-2A6B7C)

<img src="docs/home.png" width="31%" alt="首页"> <img src="docs/config.png" width="31%" alt="配置页"> <img src="docs/settings.png" width="31%" alt="设置页">

</div>

安卓代理 App，内核为 sing-box，支持 Hysteria2（含 gecko 混淆）和 VLESS（TLS + WebSocket）。Kite 不提供节点，需自备订阅或节点。

功能见 [更新公告](NOTICE.md)，设计范围见 [PLAN.md](PLAN.md)。

## 安装和使用

需要 Android 12 或更高版本，64 位 ARM 设备。

1. 从 [Releases](https://github.com/git-yafaya/kite/releases/latest) 下载 APK 并安装。
2. 打开「配置」，点击右上角的加号。订阅地址每次单独粘贴一个。也可以粘贴 `hysteria2://` 或 `vless://` 分享链接（每行一条），或导入 sing-box JSON。
3. 回到「首页」，点击「未连接」，首次使用时允许建立 VPN 连接。

## 本地调试

使用 Flutter、JDK 17 和 Android SDK，先将 [libbox 构建脚本](scripts/build_libbox.sh) 生成的 `libbox.aar` 放在 `android/app/libs/`。以下命令在项目根目录运行，调试和测试均无需正式签名。

```sh
flutter pub get
flutter test --no-pub
bash test/scripts/update_rule_sets_test.sh
flutter build apk --debug --no-pub --target-platform android-arm64
(cd android && ./gradlew -Ptarget-platform=android-arm64 :app:testDebugUnitTest)
```

正式构建需要本机的 `android/key.properties` 和对应的签名密钥。两者都不要提交。

## 许可证

[GPL-3.0](LICENSE)，Copyright (C) 2026 yafaya。安装包内含 [sing-box](https://github.com/SagerNet/sing-box) 内核，同为 GPL-3.0，版本和构建方式见 [构建脚本](scripts/build_libbox.sh)。
