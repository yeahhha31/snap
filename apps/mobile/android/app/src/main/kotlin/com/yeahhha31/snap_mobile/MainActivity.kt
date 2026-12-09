package com.yeahhha31.snap_mobile

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var wearBridge: SnapWearBridge? = null
    private var platformChannel: MethodChannel? = null
    private var permissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val platform = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "snap/platform")
        platformChannel = platform
        wearBridge = SnapWearBridge(this) { platform.invokeMethod("companionAvailable", null) }
            .also { it.start() }
        platform.setMethodCallHandler { call, result ->
            when (call.method) {
                "takeQuickAction" -> result.success(takeQuickAction())
                "publishCompanion" -> {
                    val payload = call.arguments<Map<String, Any?>>() ?: emptyMap()
                    SnapFinanceWidget.publish(this, payload)
                    wearBridge?.publish(payload)
                    result.success(null)
                }
                "watchDrafts" -> result.success(wearBridge?.drafts() ?: emptyList<Map<String, Any?>>())
                "ackWatchDraft" -> {
                    call.arguments<String>()?.let { wearBridge?.acknowledge(it) }
                    result.success(null)
                }
                "reminderPermission" -> {
                    if (Build.VERSION.SDK_INT < 33 ||
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                            PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(true)
                    } else if (permissionResult != null) {
                        result.success(false)
                    } else {
                        permissionResult = result
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 81)
                    }
                }
                "postGoalMilestone" -> {
                    val id = call.argument<String>("id")
                    val title = call.argument<String>("title")
                    val body = call.argument<String>("body")
                    result.success(id != null && title != null && body != null &&
                        SnapReminderReceiver.post(this, id, title, body,
                            call.argument<Boolean>("quiet") == true))
                }
                "replaceReminders" -> {
                    SnapReminderReceiver.replace(this, call.arguments<List<Map<String, Any?>>>() ?: emptyList())
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun takeQuickAction(): String? {
        val action = intent?.getStringExtra("snapQuickKind")
        intent?.removeExtra("snapQuickKind")
        return action?.takeIf { it == "income" || it == "expense" }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.hasExtra("snapQuickKind")) {
            platformChannel?.invokeMethod("quickActionAvailable", null)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        wearBridge?.stop()
        wearBridge = null
        platformChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code == 81) {
            permissionResult?.success(results.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            permissionResult = null
        }
    }
}
