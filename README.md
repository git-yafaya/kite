<div align="center">

# Kite

中文 | [English](README_en.md) | [更新公告](NOTICE.md)

</div>

自用的安卓代理 App，内核为 sing-box，支持 Hysteria2 及其 gecko 混淆。

当前版本为 0.1.0，功能见 [更新公告](NOTICE.md)，设计范围见 [PLAN.md](PLAN.md)。

## 本地调试

使用 Flutter、JDK 17 和 Android SDK，先将 [libbox 构建脚本](scripts/build_libbox.sh) 生成的 `libbox.aar` 放在 `android/app/libs/`。以下命令在项目根目录运行，调试和测试均无需正式签名。

```sh
flutter pub get
flutter test --no-pub
flutter build apk --debug --no-pub --target-platform android-arm64
(cd android && ./gradlew -Ptarget-platform=android-arm64 :app:testDebugUnitTest)
```

正式构建需要本机的 `android/key.properties` 和对应的签名密钥。两者都不要提交。
