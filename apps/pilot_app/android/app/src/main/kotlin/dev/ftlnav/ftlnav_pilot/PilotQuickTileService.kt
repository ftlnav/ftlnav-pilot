package dev.ftlnav.ftlnav_pilot

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/**
 * Android Quick Settings Tile (`009-C2`) allowing one-tap VPN toggle from the
 * system notification shade while honoring saved Per-App Proxy & IPv6 preferences.
 */
class PilotQuickTileService : TileService() {
    companion object {
        fun requestSync(context: Context) {
            try {
                requestListeningState(
                    context,
                    ComponentName(context, PilotQuickTileService::class.java)
                )
            } catch (_: Exception) {
            }
        }
    }

    override fun onStartListening() {
        super.onStartListening()
        syncTileUi()
    }

    override fun onClick() {
        super.onClick()
        if (PilotVpnService.isActive) {
            val stopIntent = Intent(this, PilotVpnService::class.java)
                .setAction(PilotVpnService.ACTION_STOP)
            startService(stopIntent)
            syncTileUi(forceState = Tile.STATE_INACTIVE)
            return
        }

        val prep = VpnService.prepare(this)
        if (prep != null) {
            // User has not yet granted Android VPN consent: open MainActivity cleanly.
            val launch = Intent(this, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                putExtra("auto_start_vpn", true)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val pi = PendingIntent.getActivity(
                    this,
                    902,
                    launch,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                )
                startActivityAndCollapse(pi)
            } else {
                @Suppress("DEPRECATION")
                startActivityAndCollapse(launch)
            }
            return
        }

        val startIntent = Intent(this, PilotVpnService::class.java)
            .setAction(PilotVpnService.ACTION_START)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(startIntent)
        } else {
            startService(startIntent)
        }
        syncTileUi(forceState = Tile.STATE_ACTIVE)
    }

    private fun syncTileUi(forceState: Int? = null) {
        val tile = qsTile ?: return
        val active = forceState?.let { it == Tile.STATE_ACTIVE } ?: PilotVpnService.isActive
        tile.state = if (active) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = "FTL Nav Pilot"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = if (active) "TUN Active" else "Standby"
        }
        tile.updateTile()
    }
}
