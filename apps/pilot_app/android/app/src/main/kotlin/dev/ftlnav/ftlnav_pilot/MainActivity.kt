package dev.ftlnav.ftlnav_pilot

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "ftlnav.pilot/android_vpn"
        private const val REQ_VPN_PREPARE = 4901
    }

    private var pendingStartResult: MethodChannel.Result? = null
    private var pendingMixedPort: Int = 17890
    private var pendingMtu: Int = 1500
    private var pendingDisallowed: ArrayList<String> = arrayListOf()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPlatformDirs" -> {
                        result.success(
                            mapOf(
                                "filesDir" to filesDir.absolutePath,
                                "nativeLibDir" to applicationInfo.nativeLibraryDir
                            )
                        )
                    }

                    "isVpnActive" -> {
                        result.success(PilotVpnService.isActive)
                    }

                    "stopVpn" -> {
                        val intent = Intent(this, PilotVpnService::class.java)
                            .setAction(PilotVpnService.ACTION_STOP)
                        startService(intent)
                        result.success(true)
                    }

                    "startVpn" -> {
                        if (pendingStartResult != null) {
                            result.success(
                                mapOf(
                                    "started" to false,
                                    "tunFd" to -1,
                                    "mtu" to pendingMtu,
                                    "error" to "VPN start request already in progress"
                                )
                            )
                            return@setMethodCallHandler
                        }
                        PilotVpnService.clearPendingError()
                        pendingMixedPort = call.argument<Int>("mixedPort") ?: 17890
                        pendingMtu = call.argument<Int>("mtu") ?: 1500
                        val rawList = call.argument<List<String>>("disallowedPackages") ?: emptyList()
                        pendingDisallowed = ArrayList(rawList)

                        val prepIntent = VpnService.prepare(this)
                        if (prepIntent != null) {
                            pendingStartResult = result
                            @Suppress("DEPRECATION")
                            startActivityForResult(prepIntent, REQ_VPN_PREPARE)
                        } else {
                            launchVpnService(result)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_VPN_PREPARE) {
            val res = pendingStartResult
            pendingStartResult = null
            if (res == null) return
            if (resultCode == Activity.RESULT_OK) {
                launchVpnService(res)
            } else {
                res.success(
                    mapOf(
                        "started" to false,
                        "tunFd" to -1,
                        "mtu" to pendingMtu,
                        "error" to "VPN permission denied by user"
                    )
                )
            }
        }
    }

    private fun launchVpnService(result: MethodChannel.Result) {
        val intent = Intent(this, PilotVpnService::class.java).apply {
            action = PilotVpnService.ACTION_START
            putExtra(PilotVpnService.EXTRA_MTU, pendingMtu)
            putExtra(PilotVpnService.EXTRA_MIXED_PORT, pendingMixedPort)
            putStringArrayListExtra(PilotVpnService.EXTRA_DISALLOWED, pendingDisallowed)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }

        // Poll briefly until PilotVpnService establishes the TUN fd on main looper.
        val handler = Handler(Looper.getMainLooper())
        var tries = 0
        val check = object : Runnable {
            override fun run() {
                if (PilotVpnService.isActive && PilotVpnService.activeTunFd >= 0) {
                    result.success(
                        mapOf(
                            "started" to true,
                            "tunFd" to PilotVpnService.activeTunFd,
                            "mtu" to PilotVpnService.activeMtu
                        )
                    )
                } else if (PilotVpnService.lastError != null || tries >= 20) {
                    result.success(
                        mapOf(
                            "started" to false,
                            "tunFd" to -1,
                            "mtu" to pendingMtu,
                            "error" to (PilotVpnService.lastError ?: "Timed out waiting for VpnService")
                        )
                    )
                } else {
                    tries++
                    handler.postDelayed(this, 80)
                }
            }
        }
        handler.postDelayed(check, 80)
    }
}
