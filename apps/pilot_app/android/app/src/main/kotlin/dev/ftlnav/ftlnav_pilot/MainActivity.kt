package dev.ftlnav.ftlnav_pilot

import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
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
        private const val REQ_QR_SCAN = 4902
    }

    private var pendingStartResult: MethodChannel.Result? = null
    private var pendingQrResult: MethodChannel.Result? = null
    private var pendingMixedPort: Int = 17890
    private var pendingMtu: Int = 1500
    private var pendingPerAppMode: String = "all"
    private var pendingSelectedPackages: ArrayList<String> = arrayListOf()
    private var pendingIpv6: Boolean = false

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

                    "saveVpnPrefs" -> {
                        val port = call.argument<Int>("mixedPort") ?: 17890
                        val mtu = call.argument<Int>("mtu") ?: 1500
                        val mode = call.argument<String>("perAppMode") ?: "all"
                        val pkgs = call.argument<List<String>>("selectedPackages") ?: emptyList()
                        val ipv6 = call.argument<Boolean>("ipv6Enabled") ?: false
                        PilotVpnService.savePrefs(this, port, mtu, mode, pkgs, ipv6)
                        result.success(true)
                    }

                    "listInstalledApps" -> {
                        val pm = packageManager
                        val mainIntent = Intent(Intent.ACTION_MAIN, null).apply {
                            addCategory(Intent.CATEGORY_LAUNCHER)
                        }
                        val resolved = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            pm.queryIntentActivities(
                                mainIntent,
                                PackageManager.ResolveInfoFlags.of(0)
                            )
                        } else {
                            @Suppress("DEPRECATION")
                            pm.queryIntentActivities(mainIntent, 0)
                        }
                        val seen = HashSet<String>()
                        val apps = mutableListOf<Map<String, Any>>()
                        for (ri in resolved) {
                            val ai = ri.activityInfo?.applicationInfo ?: continue
                            val pkg = ai.packageName ?: continue
                            if (pkg == packageName || !seen.add(pkg)) continue
                            val label = try {
                                pm.getApplicationLabel(ai).toString()
                            } catch (_: Exception) {
                                pkg
                            }
                            val isSys = (ai.flags and ApplicationInfo.FLAG_SYSTEM) != 0
                            apps.add(
                                mapOf(
                                    "packageName" to pkg,
                                    "label" to label,
                                    "isSystem" to isSys
                                )
                            )
                        }
                        apps.sortBy { (it["label"] as String).lowercase() }
                        result.success(apps)
                    }

                    "scanQrCode" -> {
                        if (pendingQrResult != null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        pendingQrResult = result
                        val intent = Intent(this, QrScannerActivity::class.java)
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_QR_SCAN)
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
                        pendingPerAppMode = call.argument<String>("perAppMode") ?: "all"
                        val rawList = call.argument<List<String>>("selectedPackages")
                            ?: call.argument<List<String>>("disallowedPackages")
                            ?: emptyList()
                        pendingSelectedPackages = ArrayList(rawList)
                        pendingIpv6 = call.argument<Boolean>("ipv6Enabled") ?: false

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
        if (requestCode == REQ_QR_SCAN) {
            val res = pendingQrResult
            pendingQrResult = null
            if (res == null) return
            if (resultCode == Activity.RESULT_OK) {
                res.success(data?.getStringExtra(QrScannerActivity.EXTRA_QR_RESULT))
            } else {
                res.success(null)
            }
            return
        }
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
            putExtra(PilotVpnService.EXTRA_PER_APP_MODE, pendingPerAppMode)
            putStringArrayListExtra(PilotVpnService.EXTRA_SELECTED_PACKAGES, pendingSelectedPackages)
            putExtra(PilotVpnService.EXTRA_IPV6, pendingIpv6)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }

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
