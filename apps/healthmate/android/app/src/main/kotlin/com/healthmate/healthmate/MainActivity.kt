package com.healthmate.healthmate
import io.flutter.embedding.engine.FlutterEngine

import io.flutter.embedding.android.FlutterActivity

class MainActivity: FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ExternalShareHelper.register(applicationContext, flutterEngine)
        AppUpdaterHelper.register(applicationContext, flutterEngine)
    }
}
