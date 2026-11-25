# google_mlkit_text_recognition: 保留中文识别类，忽略未使用的脚本类警告
-keep class com.google.mlkit.vision.text.chinese.** { *; }
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# sqflite_sqlcipher: JNI 需要访问 net.sqlcipher 类与 mNativeHandle 等字段，禁止 R8 混淆或裁剪
-keep class net.sqlcipher.** { *; }
-keep class net.sqlcipher.database.** { *; }
