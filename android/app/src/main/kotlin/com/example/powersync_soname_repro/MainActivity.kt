package com.example.powersync_soname_repro

import com.powersync.DatabaseDriverFactory
import com.powersync.PowerSyncDatabase
import com.powersync.db.schema.Column
import com.powersync.db.schema.Schema
import com.powersync.db.schema.Table
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

class MainActivity : FlutterActivity() {
    private val scope = CoroutineScope(Dispatchers.Main)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "repro")
            .setMethodCallHandler { call, result ->
                if (call.method == "initKotlinPowerSync") {
                    scope.launch {
                        try {
                            val db = PowerSyncDatabase(
                                factory = DatabaseDriverFactory(applicationContext),
                                schema = Schema(
                                    listOf(Table("kotlin_items", listOf(Column.text("name")))),
                                ),
                                dbFilename = "kotlin.db",
                            )
                            val version = db.get("SELECT powersync_rs_version()") {
                                it.getString(0)!!
                            }
                            result.success(version)
                        } catch (e: Throwable) {
                            result.error("KOTLIN_POWERSYNC", e.toString(), null)
                        }
                    }
                } else {
                    result.notImplemented()
                }
            }
    }
}
