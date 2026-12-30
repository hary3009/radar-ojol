package com.example.radar_ojol

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Toast

class GrabReaderService : AccessibilityService() {

    override fun onServiceConnected() {
        super.onServiceConnected()
        if (Settings.canDrawOverlays(this)) {
            startService(Intent(this, FloatingService::class.java))
        }
        Toast.makeText(this, "RadarOjol baca layar nyala", Toast.LENGTH_SHORT).show()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        val pkg = event.packageName?.toString() ?: return
        if (!pkg.contains("grab", ignoreCase = true)) return

        val root = rootInActiveWindow ?: return
        val texts = mutableListOf<String>()
        collect(root, texts)
        if (texts.isEmpty()) return

        val joined = texts.joinToString(" | ")
        val prefs = getSharedPreferences("radar", Context.MODE_PRIVATE)
        if (!prefs.getBoolean("bacaGrab", true)) return

        val layanan = when {
            joined.contains("GrabFood", true) -> "GrabFood"
            joined.contains("GrabMart", true) -> "GrabMart"
            joined.contains("GrabExpress", true) -> "GrabExpress"
            joined.contains("GrabBike", true) -> "GrabBike"
            else -> return
        }

        val argo = Regex("""Rp\s?([\d.]+)""").find(joined)?.groupValues?.get(1) ?: ""
        if (argo.isEmpty()) return

        val kunci = "$layanan-$argo"
        if (prefs.getString("kunciTerakhir", "") == kunci) return

        prefs.edit()
            .putString("kunciTerakhir", kunci)
            .putString("pendingLayanan", layanan)
            .putString("pendingArgo", argo.replace(".", ""))
            .putString("pendingTeks", joined.take(500))
            .putLong("pendingWaktu", System.currentTimeMillis())
            .apply()

        Toast.makeText(this, "Kebaca: $layanan Rp$argo", Toast.LENGTH_LONG).show()
    }

    private fun collect(node: AccessibilityNodeInfo, out: MutableList<String>) {
        node.text?.toString()?.takeIf { it.isNotBlank() }?.let { out.add(it) }
        node.contentDescription?.toString()?.takeIf { it.isNotBlank() }?.let { out.add(it) }
        for (i in 0 until node.childCount) {
            node.getChild(i)?.let { collect(it, out) }
        }
    }

    override fun onInterrupt() {}
}
