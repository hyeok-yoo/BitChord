# Fork rules, applied on top of proguard-rules.pro (see the block at the end of
# app/build.gradle.kts). Kept in their own file so upstream's can change freely.

# The native Go JNI implementation binds to this exact Java class.
# Obfuscating or renaming the JNI methods breaks app-local WireGuard at runtime.
-keep class app.morphe.extension.shared.wireguard.NativeTunnel { *; }
-keep class app.morphe.extension.shared.wireguard.NativeTunnel$InvalidProfileException { *; }
