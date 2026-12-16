package ru.gadzhilaev.takt

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val exportRequest = 16251
    private var pending: Pair<File, MethodChannel.Result>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "takt/export").setMethodCallHandler { call, result ->
            if (call.method != "save") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val file = call.argument<String>("path")?.let { File(it).canonicalFile }
            if (file == null || !file.isFile || file.parentFile?.parentFile != cacheDir.canonicalFile ||
                file.parentFile?.name?.startsWith("takt-export-") != true || pending != null) {
                result.error("unavailable", "Cannot export this file", null)
                return@setMethodCallHandler
            }
            pending = file to result
            try {
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = if (file.extension == "zip") "application/zip" else "application/octet-stream"
                    putExtra(Intent.EXTRA_TITLE, file.name)
                }
                startActivityForResult(intent, exportRequest)
            } catch (_: Exception) {
                pending = null
                result.error("picker", "No document picker", null)
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != exportRequest) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val (file, result) = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        Thread {
            try {
                requireNotNull(contentResolver.openOutputStream(uri, "wt")).use { out ->
                    file.inputStream().use { input -> input.copyTo(out, 65536) }
                }
                runOnUiThread { result.success(true) }
            } catch (_: Exception) {
                runOnUiThread { result.error("save", "Cannot write document", null) }
            }
        }.start()
    }
}
