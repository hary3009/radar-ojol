package com.example.radar_ojol

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject

class GrabReaderService : AccessibilityService() {

    private var lastEventAt = 0L

    override fun onInterrupt() {}

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val pkg = event?.packageName?.toString() ?: return
        if (pkg == packageName) return
        if (!pkg.contains("grab", ignoreCase = true)) return

        val now = System.currentTimeMillis()
        if (now - lastEventAt < 800) return
        lastEventAt = now

        val root = rootInActiveWindow ?: return
        val rootPkg = root.packageName?.toString() ?: return
        if (rootPkg == packageName || !rootPkg.contains("grab", ignoreCase = true)) return

        val texts = mutableListOf<String>()
        collect(root, texts)
        if (texts.isEmpty()) return

        val all = texts.joinToString("\n")
        val lower = all.lowercase()

        val bukanOrderan = listOf(
            "total bayar", "pembayaran berhasil", "tunjukkan kode", "scan qr",
            "riwayat", "pendapatan hari ini", "total pendapatan",
            "saldo", "dompet", "ovo cash", "insentif", "target harian",
            "performa", "rating saya", "pusat bantuan", "pengaturan"
        )
        if (bukanOrderan.any { lower.contains(it) }) return

        val service = when {
            lower.contains("bike hemat") -> "Bike Hemat"
            lower.contains("bike standard") || lower.contains("grabbike standard") -> "Bike Standard"
            lower.contains("grabfood") -> "GrabFood"
            lower.contains("grabmart") -> "GrabMart"
            lower.contains("grabexpress") || lower.contains("grab express") -> "GrabExpress"
            lower.contains("grabbike") -> "Bike Standard"
            else -> return
        }

        val tandaOrderan = listOf(
            "lokasi", "perhentian", "pick up", "pickup", "drop off", "dropoff",
            "jemput", "antar ke", "ambil di", "detail pesanan", "terima pesanan",
            "gf-", "kode pesanan", "tiba di", "saya sudah sampai"
        )
        if (tandaOrderan.none { lower.contains(it) }) return

        val incomeMatch = Regex(
            """(?i)(?<!total )(pendapatan|penghasilan|anda menerima|argo)[^\d]{0,30}Rp\s?([\d.]+)"""
        ).find(all) ?: return
        val income = incomeMatch.groupValues[2].replace(".", "").toIntOrNull() ?: return
        if (income !in 3000..1000000) return

        val km = Regex("""([\d]+[.,][\d]+)\s*km""", RegexOption.IGNORE_CASE)
            .find(all)?.groupValues?.get(1)?.replace(",", ".")?.toDoubleOrNull()

        val payment = when {
            lower.contains("qris") -> "QRIS"
            lower.contains("tunai") || lower.contains("cash") -> "Tunai"
            lower.contains("ovo") || lower.contains("non-tunai") ||
                lower.contains("nontunai") || lower.contains("grabpay") -> "Non-tunai"
            else -> ""
        }

        val lokasi = Regex("""(\d+)\s*(lokasi|perhentian)""", RegexOption.IGNORE_CASE)
            .find(all)?.groupValues?.get(1)?.toIntOrNull() ?: 0
        var ambil = 1
        var antar = 1
        if (lokasi >= 3) {
            ambil = lokasi / 2
            antar = lokasi - ambil
        }

        val kode = Regex("""(?i)\b(GF|GM|GE|GB)-?\d{3,}\b""")
            .find(all)?.value?.uppercase() ?: ""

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

        val prefs = getSharedPreferences("radar_ojol", Context.MODE_PRIVATE)
        val key = if (kode.isNotEmpty()) kode else "$service-$income-$pickup-$dropoff-$lokasi"
        val lastKey = prefs.getString("last_key", "")
        val lastKeyTime = prefs.getLong("last_key_time", 0L)
        if (key == lastKey && now - lastKeyTime < 30 * 60_000L) return

        val json = JSONObject().apply {
            put("service", service)
            put("income", income)
            put("km", km ?: 0.0)
            put("payment", payment)
            put("pickup", pickup)
            put("dropoff", dropoff)
            put("lokasi", lokasi)
            put("ambil", ambil)
            put("antar", antar)
            put("kode", kode)
            put("time", now)
        }.toString()

        prefs.edit()
            .putString("last_order", json)
            .putString("last_key", key)
            .putLong("last_key_time", now)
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
