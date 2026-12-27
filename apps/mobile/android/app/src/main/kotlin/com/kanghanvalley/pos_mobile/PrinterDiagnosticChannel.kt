package com.kanghanvalley.pos_mobile

import android.Manifest
import android.app.Activity
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** Branch-only, manually operated diagnostic. No scanning, pairing, retry,
 * cutter or drawer. A stream write is NOT physical printer acknowledgement. */
class PrinterDiagnosticChannel(
    private val activity: Activity,
    messenger: BinaryMessenger
) {
    private val spp = UUID.fromString("00001101-0000-1000-8000-00805f9b34fb")
    private val work = Executors.newSingleThreadExecutor()
    private val watchdog = Executors.newSingleThreadScheduledExecutor()
    private val busy = AtomicBoolean(false)
    @Volatile private var activeSocket: BluetoothSocket? = null
    private val channel = MethodChannel(messenger, "kanghan/qa_printer")

    private fun permitted(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            activity.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) ==
            PackageManager.PERMISSION_GRANTED

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> {
                    if (!permitted() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        activity.requestPermissions(
                            arrayOf(Manifest.permission.BLUETOOTH_CONNECT), 804
                        )
                    }
                    // Explicitly re-check after the user returns from the system dialog.
                    result.success(permitted())
                }
                "paired" -> {
                    if (!permitted()) {
                        result.error("PERMISSION", "Allow Nearby devices, then try again.", null)
                    } else {
                        try {
                            val adapter = activity.getSystemService(BluetoothManager::class.java)?.adapter
                            if (adapter == null || !adapter.isEnabled) {
                                result.error("BLUETOOTH_OFF", "Bluetooth is unavailable or disabled.", null)
                            } else {
                                result.success(adapter.bondedDevices.map { device ->
                                    mapOf(
                                        "name" to (device.name ?: "Unnamed paired device"),
                                        "address" to device.address,
                                        "sppAdvertised" to (device.uuids?.any { it.uuid == spp } == true)
                                    )
                                })
                            }
                        } catch (_: Exception) {
                            result.error("PAIRED_FAILED", "Could not read paired devices.", null)
                        }
                    }
                }
                "send" -> {
                    val address = call.argument<String>("address")
                    val bytes = call.argument<ByteArray>("bytes")
                    val confirmed = call.argument<Boolean>("profileConfirmed") == true
                    if (!permitted() || address == null || bytes == null ||
                        !confirmed || !validRaster(bytes)) {
                        result.error("REJECTED", "Permission, explicit profile and synthetic raster required.", null)
                    } else if (!busy.compareAndSet(false, true)) {
                        result.error("BUSY", "One diagnostic attempt at a time.", null)
                    } else {
                        work.execute {
                            var offered = 0
                            var detail = "No bytes offered. Check the selected paired printer/profile."
                            try {
                                val adapter = activity.getSystemService(BluetoothManager::class.java)?.adapter
                                    ?: throw IllegalStateException("No Bluetooth")
                                if (!adapter.isEnabled) throw IllegalStateException("Bluetooth off")
                                val device = adapter.bondedDevices.singleOrNull { it.address == address }
                                    ?: throw IllegalStateException("Not paired")
                                // Explicit classic SPP only; no insecure/channel-number fallback.
                                val socket = device.createRfcommSocketToServiceRecord(spp)
                                activeSocket = socket
                                val timeout = watchdog.schedule({
                                    runCatching { socket.close() }
                                }, 10, TimeUnit.SECONDS)
                                try {
                                    socket.connect()
                                    offered = bytes.size
                                    socket.outputStream.write(bytes)
                                    socket.outputStream.flush()
                                    detail = "Stream write returned; inspect actual paper. Outcome unconfirmed."
                                } finally {
                                    timeout.cancel(false)
                                }
                            } catch (_: Exception) {
                                if (offered > 0) {
                                    detail = "Interrupted or ambiguous send. Inspect paper; do not retry blindly."
                                }
                            } finally {
                                runCatching { activeSocket?.close() }
                                activeSocket = null
                                busy.set(false)
                            }
                            activity.runOnUiThread {
                                result.success(mapOf(
                                    "outcome" to if (offered == 0) "notSent" else "unconfirmed",
                                    "bytesOffered" to offered,
                                    "detail" to detail
                                ))
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    // Only bounded GS v 0 normal-scale raster bands; no trailing commands.
    private fun validRaster(bytes: ByteArray): Boolean {
        if (bytes.isEmpty() || bytes.size > 160000) return false
        var offset = 0
        while (offset < bytes.size) {
            if (offset + 8 > bytes.size) return false
            fun u(i: Int) = bytes[offset + i].toInt() and 255
            if (u(0) != 0x1d || u(1) != 0x76 || u(2) != 0x30 || u(3) != 0) return false
            val width = u(4) + 256 * u(5)
            val rows = u(6) + 256 * u(7)
            if (width !in listOf(48, 64, 72) || rows !in 1..64) return false
            offset += 8 + width * rows
            if (offset > bytes.size) return false
        }
        return offset == bytes.size
    }

    fun close() {
        channel.setMethodCallHandler(null)
        runCatching { activeSocket?.close() }
        work.shutdownNow()
        watchdog.shutdownNow()
    }
}
