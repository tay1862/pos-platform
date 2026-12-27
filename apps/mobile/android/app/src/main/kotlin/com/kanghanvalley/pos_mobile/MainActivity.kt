package com.kanghanvalley.pos_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var printerDiagnostic: PrinterDiagnosticChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        printerDiagnostic = PrinterDiagnosticChannel(
            this, flutterEngine.dartExecutor.binaryMessenger
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        printerDiagnostic?.close()
        printerDiagnostic = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
