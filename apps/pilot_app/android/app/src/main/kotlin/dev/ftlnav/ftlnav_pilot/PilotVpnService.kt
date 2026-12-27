package dev.ftlnav.ftlnav_pilot

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor

/**
 * Thin GPL-3.0 Android VpnService establishing a loop-free TUN interface and
 * exposing the native `tun_fd` to shared Rust `pilot-core` + `libmihomo.so`.
 */
class PilotVpnService : VpnService() {
    private var tunInterface: ParcelFileDescriptor? = null

    companion object {
        const val ACTION_START = "dev.ftlnav.ftlnav_pilot.VPN_START"
        const val ACTION_STOP = "dev.ftlnav.ftlnav_pilot.VPN_STOP"
        const val EXTRA_MTU = "mtu"
        const val EXTRA_MIXED_PORT = "mixed_port"
        const val EXTRA_DISALLOWED = "disallowed_packages"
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
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: ACTION_START
        if (action == ACTION_STOP) {
            teardownAndStopForeground()
            stopSelf()
            return START_NOT_STICKY
        }

        // Reset stale errors immediately on new start attempt before establishing TUN.
        lastError = null
        val mtu = intent?.getIntExtra(EXTRA_MTU, 1500) ?: 1500
        val mixedPort = intent?.getIntExtra(EXTRA_MIXED_PORT, 17890) ?: 17890
        val disallowed = intent?.getStringArrayListExtra(EXTRA_DISALLOWED) ?: arrayListOf()

        ensureNotificationChannel()
        startForeground(NOTIF_ID, buildNotification(mixedPort))

        try {
            closeTunFdOnly()
            val builder = Builder()
                .setSession("FTL Nav Pilot")
                .setMtu(mtu)
                .addAddress("172.19.0.1", 30)
                .addDnsServer("172.19.0.2")
                .addRoute("0.0.0.0", 0)

            // Prevent routing loops by always excluding FTL Nav Pilot (and its libmihomo.so child).
            try {
                builder.addDisallowedApplication(packageName)
            } catch (_: Exception) {
            }
            for (pkg in disallowed) {
                if (pkg.isNotBlank() && pkg != packageName) {
                    try {
                        builder.addDisallowedApplication(pkg)
                    } catch (_: Exception) {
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

    private fun buildNotification(mixedPort: Int): Notification {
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
        return builder
            .setContentTitle("FTL Nav Pilot")
            .setContentText("TUN tunnel active · mixed port $mixedPort")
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
