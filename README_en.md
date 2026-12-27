<div align="center">

<img src="docs/icon.svg" width="96" alt="Kite icon">

# Kite

[中文](README.md) | English | [Release notes](NOTICE.md)

[![Release](https://img.shields.io/github/v/release/git-yafaya/kite?label=release)](https://github.com/git-yafaya/kite/releases/latest) [![License](https://img.shields.io/badge/license-GPL--3.0-2A6B7C)](LICENSE) ![Platform](https://img.shields.io/badge/Android-12%2B%20arm64-2A6B7C)

<img src="docs/home.png" width="31%" alt="Home"> <img src="docs/config.png" width="31%" alt="Nodes"> <img src="docs/settings.png" width="31%" alt="Settings">

</div>

An Android proxy app built on the sing-box core, with support for Hysteria2 (including gecko obfuscation) and VLESS (TLS + WebSocket). Kite does not provide any nodes; bring your own subscription or nodes. The interface is in Chinese.

See the [release notes](NOTICE.md) for features and [PLAN.md](PLAN.md) for the design scope (both in Chinese).

## Install and use

Requires Android 12 or later on a 64-bit ARM device.

1. Download the APK from [Releases](https://github.com/git-yafaya/kite/releases/latest) and install it.
2. Open 配置 (Nodes) and tap the plus button at the top right. Paste one subscription URL at a time. You can also paste `hysteria2://` or `vless://` links, one per line, or import sing-box JSON.
3. Go back to 首页 (Home), tap 未连接 (Not connected), and allow the VPN connection the first time.

## Local development

Use Flutter, JDK 17 and the Android SDK. The [libbox build script](scripts/build_libbox.sh) places `libbox.aar` in `android/app/libs/`. Run these commands from the project root. Debug builds and tests do not need release signing credentials.

```sh
flutter pub get
flutter test --no-pub
bash test/scripts/update_rule_sets_test.sh
flutter build apk --debug --no-pub --target-platform android-arm64
(cd android && ./gradlew -Ptarget-platform=android-arm64 :app:testDebugUnitTest)
```

Release builds require a local `android/key.properties` file and its matching keystore. Keep both out of version control.

## License

[GPL-3.0](LICENSE), Copyright (C) 2026 yafaya. The APK includes the [sing-box](https://github.com/SagerNet/sing-box) core, also under GPL-3.0; see the [build script](scripts/build_libbox.sh) for its version and build steps.
