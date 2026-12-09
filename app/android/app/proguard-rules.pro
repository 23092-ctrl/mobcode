# Plugins whose Kotlin/Java code is called from Dart through JNI (jnigen).
# R8 cannot see those call sites and strips/renames the methods, which fails
# at runtime in release only (NoSuchMethodError), so keep them whole.
-keep class io.flutter.plugins.sharedpreferences.** { *; }
-keep class io.flutter.plugins.pathprovider.** { *; }
-keep class com.github.dart_lang.jni.** { *; }
-keep class kotlin.coroutines.Continuation { *; }
# The JNI glue calls suspend functions: it needs the Kotlin coroutine
# runtime and function interfaces by their real names.
-keep class kotlin.coroutines.** { *; }
-keep class kotlinx.coroutines.** { *; }
-keep class kotlin.jvm.functions.** { *; }
-keep class kotlin.Unit { *; }
-keep class kotlin.Result { *; }
-keep class kotlin.Result$Failure { *; }
