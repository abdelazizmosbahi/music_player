# jaudiotagger uses reflection for tag frame classes
-keep class org.jaudiotagger.** { *; }
-dontwarn org.jaudiotagger.**
-dontwarn javax.imageio.**
-dontwarn java.awt.**

# Google Mobile Ads uses WorkManager, whose Room database is created by name:
# without these the release crashed at start ("Failed to create an instance
# of androidx.work.impl.WorkDatabase").
-keep class androidx.work.** { *; }
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keep class androidx.room.** { *; }
-dontwarn androidx.room.**
