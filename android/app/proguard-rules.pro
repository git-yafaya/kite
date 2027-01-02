# gomobile JNI 运行时与 sing-box (libbox) 跨语言反射/回调契约
-keep class go.** { *; }
-keep class io.nekohasekai.libbox.** { *; }
-keep class * implements io.nekohasekai.libbox.** {
    public <methods>;
}

# Android 四大组件入口（与 AndroidManifest.xml 对齐，保留系统反射实例化入口）
-keep public class com.yafaya.kite.MainActivity { public <init>(); }
-keep public class com.yafaya.kite.vpn.KiteVpnService { public <init>(); }
-keep public class com.yafaya.kite.vpn.VpnTileService { public <init>(); }
-keep public class com.yafaya.kite.vpn.TileSettingsActivity { public <init>(); }
-keep public class com.yafaya.kite.vpn.BootReceiver { public <init>(); }

# 保留源码文件名与行号表，确保崩溃堆栈可读且几乎不增加包体
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
