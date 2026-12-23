# The encrypted offline copy (lib/core/offline/): sqflite_sqlcipher uses SQLCipher for Android
# (net.zetetic:sqlcipher-android), whose classes are reached from its native library by name. R8 must keep them.
-keep class net.zetetic.database.** { *; }
