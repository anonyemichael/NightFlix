# libtorrent4j: the native library calls back into these Java classes by name
# (SWIG directors), so R8 must not rename or remove them.
-keep class org.libtorrent4j.** { *; }
-keepclassmembers class org.libtorrent4j.** { *; }
-dontwarn org.libtorrent4j.**

# Our MethodChannel / service classes are referenced from the manifest and Flutter
-keep class com.example.movie_app_android.** { *; }
