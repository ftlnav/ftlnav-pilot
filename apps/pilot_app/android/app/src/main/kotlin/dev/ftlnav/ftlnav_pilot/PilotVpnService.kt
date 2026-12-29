package dev.ftlnav.ftlnav_pilot

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor

/**
 * Thin GPL-3.0 Android VpnService establishing a loop-free TUN interface with
 * Per-App Proxy (all / bypass blacklist / only whitelist), optional IPv6 routing,
 * Quick Settings Tile sync, and native `tun_fd` handoff to Rust `pilot-core` + `libmihomo.so`.
 */
class PilotVpnService : VpnService() {
    private var tunInterface: ParcelFileDescriptor? = null

    companion object {
        const val ACTION_START = "dev.ftlnav.ftlnav_pilot.VPN_START"
        const val ACTION_STOP = "dev.ftlnav.ftlnav_pilot.VPN_STOP"
        const val EXTRA_MTU = "mtu"
        const val EXTRA_MIXED_PORT = "mixed_port"
        const val EXTRA_DISALLOWED = "disallowed_packages"
        const val EXTRA_PER_APP_MODE = "per_app_mode" // "all" | "bypass" | "only"
        const val EXTRA_SELECTED_PACKAGES = "selected_packages"
        const val EXTRA_IPV6 = "ipv6_enabled"
        const val PREFS_NAME = "ftlnav_pilot_vpn_prefs"
        private const val CHANNEL_ID = "ftlnav_pilot_vpn"
        private const val NOTIF_ID = 9001

        @Volatile
        var isActive: Boolean = false
            private set

        @Volatile
        var activeTunFd: Int = -1
            private set

        @Volatile
        var activeMtu: Int = 1500
            private set

        @Volatile
        var lastError: String? = null
            private set

        fun clearPendingError() {
            lastError = null
        }

        fun savePrefs(
            context: Context,
            mixedPort: Int,
            mtu: Int,
            perAppMode: String,
            selectedPackages: List<String>,
            ipv6Enabled: Boolean
        ) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putInt("mixed_port", mixedPort)
                .putInt("mtu", mtu)
                .putString("per_app_mode", perAppMode)
                .putStringSet("selected_packages", selectedPackages.toSet())
                .putBoolean("ipv6_enabled", ipv6Enabled)
                .apply()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: ACTION_START
        if (action == ACTION_STOP) {
            teardownAndStopForeground()
            stopSelf()
            return START_NOT_STICKY
        }

        lastError = null
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val mtu = intent?.getIntExtra(EXTRA_MTU, prefs.getInt("mtu", 1500)) ?: 1500
        val mixedPort = intent?.getIntExtra(EXTRA_MIXED_PORT, prefs.getInt("mixed_port", 17890)) ?: 17890
        val perAppMode = intent?.getStringExtra(EXTRA_PER_APP_MODE)
            ?: prefs.getString("per_app_mode", "all")
            ?: "all"
        val selectedPackages = intent?.getStringArrayListExtra(EXTRA_SELECTED_PACKAGES)
            ?: intent?.getStringArrayListExtra(EXTRA_DISALLOWED)
            ?: ArrayList(prefs.getStringSet("selected_packages", emptySet()) ?: emptySet())
        val ipv6Enabled = if (intent?.hasExtra(EXTRA_IPV6) == true) {
            intent.getBooleanExtra(EXTRA_IPV6, false)
        } else {
            prefs.getBoolean("ipv6_enabled", false)
        }

        savePrefs(this, mixedPort, mtu, perAppMode, selectedPackages, ipv6Enabled)

        ensureNotificationChannel()
        startForeground(NOTIF_ID, buildNotification(mixedPort, perAppMode, ipv6Enabled))

        try {
            closeTunFdOnly()
            val builder = Builder()
                .setSession("FTL Nav Pilot")
                .setMtu(mtu)
                .addAddress("172.19.0.1", 30)
                .addDnsServer("172.19.0.2")
                .addRoute("0.0.0.0", 0)

            if (ipv6Enabled) {
                builder
                    .addAddress("fdfe:dcba:9876::1", 126)
                    .addDnsServer("fdfe:dcba:9876::2")
                    .addRoute("::", 0)
            }

            if (perAppMode == "only" && selectedPackages.isNotEmpty()) {
                // Whitelist mode: ONLY route explicitly selected apps (never include self to prevent loops).
                var addedAny = false
                for (pkg in selectedPackages) {
                    if (pkg.isNotBlank() && pkg != packageName) {
                        try {
                            builder.addAllowedApplication(pkg)
                            addedAny = true
                        } catch (_: Exception) {
                        }
                    }
                }
                if (!addedAny) {
                    try {
                        builder.addDisallowedApplication(packageName)
                    } catch (_: Exception) {
                    }
                }
            } else {
                // Default ("all") or Blacklist ("bypass") mode: always exclude FTL Nav Pilot (loop-free!).
                try {
                    builder.addDisallowedApplication(packageName)
                } catch (_: Exception) {
                }
                if (perAppMode == "bypass") {
                    for (pkg in selectedPackages) {
                        if (pkg.isNotBlank() && pkg != packageName) {
                            try {
                                builder.addDisallowedApplication(pkg)
                            } catch (_: Exception) {
                            }
                        }
                    }
                }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                builder.setMetered(false)
            }

            val pfd = builder.establish()
                ?: throw IllegalStateException("VpnService.Builder.establish() returned null")
            tunInterface = pfd
            activeTunFd = pfd.fd
            activeMtu = mtu
            isActive = true
            lastError = null
            PilotQuickTileService.requestSync(this)
        } catch (e: Exception) {
            lastError = e.message ?: e.toString()
            teardownAndStopForeground()
            stopSelf()
        }
        return START_STICKY
    }

    override fun onRevoke() {
        teardownAndStopForeground()
        stopSelf()
        super.onRevoke()
    }

    override fun onDestroy() {
        teardownAndStopForeground()
        super.onDestroy()
    }

    private fun closeTunFdOnly() {
        isActive = false
        activeTunFd = -1
        try {
            tunInterface?.close()
        } catch (_: Exception) {
        }
        tunInterface = null
        PilotQuickTileService.requestSync(this)
    }

    private fun teardownAndStopForeground() {
        closeTunFdOnly()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                CHANNEL_ID,
                "FTL Nav Pilot VPN",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Active encrypted proxy tunnel status"
                setShowBadge(false)
            }
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(mixedPort: Int, perAppMode: String, ipv6: Boolean): Notification {
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val stopIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, PilotVpnService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val modeTag = when (perAppMode) {
            "bypass" -> "Bypass"
            "only" -> "Whitelist"
            else -> "All Apps"
        }
        val ipTag = if (ipv6) "IPv4+IPv6" else "IPv4"
        return builder
            .setContentTitle("FTL Nav Pilot")
            .setContentText("TUN active · port $mixedPort · $modeTag · $ipTag")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setOngoing(true)
            .setContentIntent(openIntent)
            .addAction(
                Notification.Action.Builder(
                    null,
                    "Disconnect",
                    stopIntent
                ).build()
            )
            .build()
    }
}
