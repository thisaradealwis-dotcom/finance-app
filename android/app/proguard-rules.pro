# The PDF reader loads parts of itself by name.
-keep class com.tom_roush.** { *; }
-keep class org.bouncycastle.** { *; }
-dontwarn org.bouncycastle.**
-dontwarn com.gemalto.jp2.**

# The scheduler and its database are created by name when the app starts.
# Without these the release build removes their constructors and the app closes.
-keep class androidx.work.** { *; }
-keep class androidx.startup.** { *; }
-keep class * extends androidx.room.RoomDatabase { *; }

# The encrypted database is loaded by name from native code.
-keep class net.sqlcipher.** { *; }
-keep class net.zetetic.** { *; }
