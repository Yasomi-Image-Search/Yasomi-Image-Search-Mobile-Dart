package org.yasomi.yasomi_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var exports: DownloadExports? = null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        exports = DownloadExports(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.yasomi/downloads")
            .setMethodCallHandler { call, result -> exports!!.handle(call, result) }
    }
    override fun onDestroy() {
        exports?.close()
        super.onDestroy()
    }
}