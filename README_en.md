<div align="center">

# Kite

[中文](README.md) | English | [Release notes](NOTICE.md)

</div>

A personal Android proxy app built on the sing-box core, with support for Hysteria2 and its gecko obfuscation.

The current version is 0.1.0. See the [release notes](NOTICE.md) for features and [PLAN.md](PLAN.md) for the design scope (both in Chinese).

## Local development

Use Flutter, JDK 17 and the Android SDK. The [libbox build script](scripts/build_libbox.sh) places `libbox.aar` in `android/app/libs/`. Run these commands from the project root. Debug builds and tests do not need release signing credentials.

```sh
flutter pub get
flutter test --no-pub
flutter build apk --debug --no-pub --target-platform android-arm64
(cd android && ./gradlew -Ptarget-platform=android-arm64 :app:testDebugUnitTest)
```

Release builds require a local `android/key.properties` file and its matching keystore. Keep both out of version control.
