# Rust resolves the verifier classes, methods, and fields by name through JNI.
-keep class org.rustls.platformverifier.** { *; }
# Rust invokes AndroidPlatformHost callbacks and resolves its static JNI methods by name.
-keep class tech.taicheng.keeva.AndroidPlatformHost { *; }
