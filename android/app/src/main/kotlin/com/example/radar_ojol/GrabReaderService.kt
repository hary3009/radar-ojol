package com.example.radar_ojol

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject

class GrabReaderService : AccessibilityService() {

    private var lastSaved = ""
    private var lastTime = 0L

    override fun onInterrupt() {}

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val pkg = event?.packageName?.toString() ?: return
        if (!pkg.contains("grab", ignoreCase = true)) return

        val root = rootInActiveWindow ?: return
        val texts = mutableListOf<String>()
        collect(root, texts)
        if (texts.isEmpty()) return

        val all = texts.joinToString("\n")
        val lower = all.lowercase()

        val isPaymentScreen = lower.contains("total bayar") ||
            lower.contains("pembayaran berhasil") ||
            lower.contains("tunjukkan kode") ||
            lower.contains("scan qr")
        if (isPaymentScreen) return

        val service = when {
            lower.contains("bike hemat") -> "Bike Hemat"
            lower.contains("bike standard") || lower.contains("grabbike standard") -> "Bike Standard"
            lower.contains("grabfood") -> "GrabFood"
            lower.contains("grabmart") -> "GrabMart"
            lower.contains("grabexpress") -> "GrabExpress"
            lower.contains("grabbike") || lower.contains("bike") -> "Bike Standard"
            else -> return
        }

        val amounts = Regex("""Rp\s?([\d.]+)""").findAll(all)
            .mapNotNull { it.groupValues[1].replace(".", "").toIntOrNull() }
            .filter { it in 3000..500000 }
            .toList()
        if (amounts.isEmpty()) return

        var income: Int? = null
        val incomeMatch = Regex("""(?i)(pendapatan|penghasilan|anda menerima|total pendapatan)[^\d]{0,30}Rp\s?([\d.]+)""")
            .find(all)
        if (incomeMatch != null) {
            income = incomeMatch.groupValues[2].replace(".", "").toIntOrNull()
        }
        if (income == null) {
            income = if (service.startsWith("Bike")) {
                amounts.filter { it >= 10200 }.minOrNull()
            } else {
                amounts.maxOrNull()
            }
        }
        if (income == null) return

        val passengerFare = amounts.firstOrNull { it != income }

        val km = Regex("""([\d]+[.,][\d]+)\s*km""", RegexOption.IGNORE_CASE)
            .find(all)?.groupValues?.get(1)?.replace(",", ".")?.toDoubleOrNull()

        val payment = when {
            lower.contains("qris") -> "QRIS"
            lower.contains("tunai") || lower.contains("cash") -> "Tunai"
            lower.contains("ovo") || lower.contains("non-tunai") ||
                lower.contains("nontunai") || lower.contains("grabpay") -> "Non-tunai"
            else -> ""
        }

        fun afterLabel(vararg labels: String): String {
            for (i in texts.indices) {
                val t = texts[i].trim().lowercase()
                if (labels.any { t == it || t.startsWith(it) }) {
                    for (j in i + 1 until minOf(i + 4, texts.size)) {
                        val v = texts[j].trim()
                        if (v.length >= 4 && !v.startsWith("Rp")) return v
                    }
                }
            }
            return ""
        }

        val pickup = afterLabel("pick up", "pickup", "jemput", "ambil", "lokasi penjemputan")
        val dropoff = afterLabel("drop off", "dropoff", "antar", "tujuan", "lokasi pengantaran")

        val json = JSONObject().apply {
            put("service", service)
            put("income", income)
            put("passengerFare", passengerFare ?: 0)
            put("km", km ?: 0.0)
            put("payment", payment)
            put("pickup", pickup)
            put("dropoff", dropoff)
            put("time", System.currentTimeMillis())
        }.toString()

        val now = System.currentTimeMillis()
        val key = "$service-$income-$pickup-$dropoff"
        if (key == lastSaved && now - lastTime < 60_000) return
        lastSaved = key
        lastTime = now

        getSharedPreferences("radar_ojol", Context.MODE_PRIVATE)
            .edit()
            .putString("last_order", json)
            .apply()
    }

    private fun collect(node: AccessibilityNodeInfo, out: MutableList<String>) {
        node.text?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { out.add(it) }
        node.contentDescription?.toString()?.trim()
            ?.takeIf { it.isNotEmpty() }?.let { out.add(it) }
        for (i in 0 until node.childCount) {
            node.getChild(i)?.let { collect(it, out) }
        }
    }
}
