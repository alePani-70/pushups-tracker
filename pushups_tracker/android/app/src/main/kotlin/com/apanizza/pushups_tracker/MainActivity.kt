package com.apanizza.pushups_tracker

import com.apanizza.pushups_tracker.wear.WearBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var wearBridge: WearBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Konatus Watch bridge (MethodChannel com.apanizza.konatus/wear).
        wearBridge = WearBridge(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        wearBridge?.dispose()
        wearBridge = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
