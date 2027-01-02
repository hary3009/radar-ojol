package com.example.radar_ojol

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject

// Update Jan 2027: state machine Bike dari data layar asli.
// Sudah sampai -> Jemput -> Turunkan -> Pembayaran/QRIS -> rating.
// Argo dikunci dari layar jalan. Angka layar pembayaran TIDAK dipakai.
// Orderan selesai masuk antrian di "last_order" (JSON array), diimpor main.dart.
// Fix: cek Nontunai SEBELUM Tunai (kata "nontunai" mengandung "tunai").
// Fix: jam orderan = jam mulai trip (pickup), jam selesai dikirim terpisah.
class GrabReaderService : AccessibilityService() {

    private val prefs get() = getSharedPreferences("radar_ojol", Context.MODE_PRIVATE)
    private var lastKey = ""
    private var lastTime = 0L
    private var lastBacaMs = 0L
    private var lastHash = 0

    override fun onInterrupt() {}

    private fun toast(msg: String) {
        Handler(Looper.getMainLooper()).post {
            Toast.makeText(this, msg, Toast.LENGTH_SHORT).show()
        }
    }

    private fun rp(v: Int): String =
        "Rp" + v.toString().reversed().chunked(3).joinToString(".").reversed()

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val pkg = event?.packageName?.toString() ?: return
        if (!pkg.contains("grab", ignoreCase = true)) return
        // Hemat baterai: layar Grab berubah terus (peta, timer, sisa jarak).
        // Baca paling cepat 800ms sekali, layar trip nggak hilang secepat itu.
        val nowMs = System.currentTimeMillis()
        if (nowMs - lastBacaMs < 800) return
        lastBacaMs = nowMs
        val root = rootInActiveWindow ?: return
        val raw = mutableListOf<String>()
        collect(root, raw)
        // Buang gangguan: notif, chat template, banner, NMID, hitung mundur
        val noise = listOf(
            "audioprotect", "perjalanan anda sedang direkam", "saya ke sana sekarang",
            "memilih rute tertentu", "membagikan lokasinya", "nmid", "kedaluwarsa",
            "kode qr tidak berfungsi", "ganti ke pembayaran", "setelah qr discan",
            "grabmaps", "lokasi", "gambaran", "arahkan"
        )
        val texts = raw.map { it.trim() }.filter { t ->
            t.isNotEmpty() && noise.none { t.lowercase().contains(it) }
        }
        if (texts.isEmpty()) return
        val all = texts.joinToString("\n")
        // Isi layar sama persis dengan bacaan lalu: tidur lagi aja
        val h = all.hashCode()
        if (h == lastHash) return
        lastHash = h
        val lower = all.lowercase()

        // --- Layar pembatalan: trip batal, bersihkan ingatan, JANGAN dicatat ---
        if ((lower.contains("orderan dibatalkan") ||
                lower.contains("pesanan dibatalkan") ||
                lower.contains("perjalanan dibatalkan") ||
                lower.contains("trip dibatalkan") ||
                lower.contains("anda membatalkan")) &&
            prefs.getInt("trip_income", 0) > 0) {
            prefs.edit().remove("trip_income").remove("trip_service")
                .remove("trip_pickup").remove("trip_dropoff")
                .remove("trip_payment").remove("trip_stage").remove("trip_start")
                .remove("trip_km")
                .apply()
            toast("Orderan batal bro, nggak dicatat")
            return
        }

        // --- Layar rating: penutup trip, pendapatan bersih buat konfirmasi ---
        if (lower.contains("nilai pengalaman anda") ||
            lower.contains("pendapatan bersih anda")) {
            val bersih = Regex("""(?i)pendapatan bersih anda\s*Rp\s?([\d.]+)""")
                .find(all)?.groupValues?.get(1)?.replace(".", "")?.toIntOrNull()
            selesaikanTrip(bersih)
            return
        }

        // --- Layar pembayaran / QRIS: tandai tahap, JANGAN ambil angkanya ---
        if (lower.contains("pembayaran untuk") ||
            lower.contains("konfirmasi pembayaran") ||
            lower.contains("tidak perlu menagih") ||
            lower.contains("qris")) {
            if (prefs.getInt("trip_income", 0) > 0) {
                prefs.edit().putString("trip_stage", "pembayaran").apply()
            }
            return
        }

        val service = when {
            lower.contains("bike hemat") -> "Bike Hemat"
            lower.contains("bike standard") || lower.contains("grabbike standard") ||
                lower.contains("bike standar") -> "Bike Standard"
            lower.contains("grabfood") -> "GrabFood"
            lower.contains("grabmart") -> "GrabMart"
            lower.contains("grabexpress") -> "GrabExpress"
            lower.contains("grabbike") -> "Bike Standard"
            else -> return
        }
        val isBike = service.startsWith("Bike")
        val amounts = Regex("""Rp\s?([\d.]+)""").findAll(all)
            .mapNotNull { it.groupValues[1].replace(".", "").toIntOrNull() }
            .filter { it in 5000..500000 }.toList()
        if (amounts.isEmpty()) return

        // Rapatkan dulu: "Non Tunai" / "non-tunai" / "nontunai" semua
        // jadi "nontunai". Tanpa ini cek nontunai nggak pernah kena
        // kalau Grab nulisnya pakai spasi, lalu kata "tunai" di
        // dalamnya yang kena duluan.
        val rapat = lower.replace(Regex("[\\s\\-_]"), "")
        val payment = when {
            rapat.contains("pembayarankodeqr") || rapat.contains("qris") -> "QRIS"
            rapat.contains("nontunai") || rapat.contains("ovo") ||
                rapat.contains("grabpay") -> "Non-tunai"
            rapat.contains("tunai") || rapat.contains("cash") -> "Tunai"
            else -> ""
        }

        if (isBike) {
            val stage = when {
                lower.contains("drop off passenger") || texts.any { it == "Turunkan" } -> "antar"
                texts.any { it == "Jemput" } -> "jemput"
                texts.any { it == "Sudah sampai" } -> "menuju_jemput"
                lower.contains("pick up passenger") -> "menuju_jemput"
                else -> return // bukan layar trip, cuekin
            }
            // Alamat: teks panjang berkoma, bukan nama layanan/tombol
            val alamat = texts.filter {
                it.length >= 12 && it.contains(",") &&
                    !it.startsWith("Rp") && !it.contains("Passenger", true)
            }.maxByOrNull { it.length } ?: ""
            val e = prefs.edit()
            val incomeLama = prefs.getInt("trip_income", 0)
            // Trip baru kalau belum ada / layanan beda dan tahap awal
            val tahapLama = prefs.getString("trip_stage", "")
            val tripBaru = incomeLama == 0 || (stage == "menuju_jemput" &&
                (tahapLama == "pembayaran" || tahapLama == "antar" ||
                    amounts.first() != incomeLama))
            if (tripBaru) {
                e.putLong("trip_start", System.currentTimeMillis())
                e.putString("trip_pickup", ""); e.putString("trip_dropoff", "")
                e.putString("trip_payment", "")
                e.putInt("trip_income", amounts.first())
                e.putFloat("trip_km", 0f)
            }
            e.putString("trip_service", service)
            // Argo dikunci: cuma diisi sekali dari layar jalan
            if (incomeLama == 0) e.putInt("trip_income", amounts.first())
            if (payment.isNotEmpty()) e.putString("trip_payment", payment)
            e.putString("trip_stage", stage)
            // Km trip: sisa jarak terbesar yang kebaca pas tahap antar
            if (stage == "antar") {
                val sisa = Regex("""([\d]+[.,][\d]+)\s*km""", RegexOption.IGNORE_CASE)
                    .find(all)?.groupValues?.get(1)?.replace(",", ".")?.toFloatOrNull()
                if (sisa != null && sisa > prefs.getFloat("trip_km", 0f)) {
                    e.putFloat("trip_km", sisa)
                }
            }
            if (alamat.isNotEmpty()) {
                if (stage == "antar") e.putString("trip_dropoff", alamat)
                else if (prefs.getString("trip_pickup", "").isNullOrEmpty())
                    e.putString("trip_pickup", alamat)
            }
            e.apply()
            return
        }

        // --- Non-Bike: perilaku lama, kirim ke form (auto=false) ---
        var income: Int? = Regex("""(?i)(pendapatan|penghasilan|anda menerima|total pendapatan)[^\d]{0,30}Rp\s?([\d.]+)""")
            .find(all)?.groupValues?.get(2)?.replace(".", "")?.toIntOrNull()
        if (income == null) income = amounts.maxOrNull()
        if (income == null) return
        val km = Regex("""([\d]+[.,][\d]+)\s*km""", RegexOption.IGNORE_CASE)
            .find(all)?.groupValues?.get(1)?.replace(",", ".")?.toDoubleOrNull()
        val key = "$service-$income"
        val now = System.currentTimeMillis()
        if (key == lastKey && now - lastTime < 60_000) return
        lastKey = key; lastTime = now
        antre(JSONObject().apply {
            put("service", service); put("income", income)
            put("km", km ?: 0.0); put("payment", payment)
            put("pickup", ""); put("dropoff", "")
            put("time", now); put("auto", false)
        })
    }

    private fun selesaikanTrip(bersih: Int?) {
        val incomeKunci = prefs.getInt("trip_income", 0)
        // Nggak ada trip aktif = layar selesai ini sudah pernah dicatat.
        // Tanpa penjaga ini, panggilan kedua bikin kartu kosong
        // berlabel Hemat (label bawaan) dengan argo yang sama.
        if (incomeKunci <= 0) return
        val income = if (bersih != null && bersih >= 5000) bersih else incomeKunci
        if (income <= 0) return
        val start = prefs.getLong("trip_start", 0L)
        val key = "selesai-$income"
        val now = System.currentTimeMillis()
        if (key == lastKey && now - lastTime < 120_000) return
        lastKey = key; lastTime = now
        antre(JSONObject().apply {
            put("service", prefs.getString("trip_service", "Bike Hemat"))
            put("income", income)
            put("km", prefs.getFloat("trip_km", 0f).toDouble())
            put("payment", prefs.getString("trip_payment", ""))
            put("pickup", prefs.getString("trip_pickup", ""))
            put("dropoff", prefs.getString("trip_dropoff", ""))
            // Jam tampil = jam mulai trip (pickup), jam selesai terpisah
            // buat timer nunggu di main.dart.
            put("time", if (start > 0) start else now)
            put("end_time", now)
            put("auto", true)
            put("sidik", "auto-$start-$income")
        })
        prefs.edit().remove("trip_income").remove("trip_service")
            .remove("trip_pickup").remove("trip_dropoff")
            .remove("trip_payment").remove("trip_stage").remove("trip_start")
                .remove("trip_km")
            .apply()
        toast("Tercatat ${rp(income)} bro")
    }

    // Antrian JSON array di slot last_order yang sudah ada,
    // jadi MainActivity nggak perlu diubah buat bagian ini.
    private fun antre(obj: JSONObject) {
        val lama = prefs.getString("last_order", "") ?: ""
        val arr = try {
            if (lama.trim().startsWith("[")) JSONArray(lama) else JSONArray()
        } catch (_: Exception) { JSONArray() }
        arr.put(obj)
        prefs.edit().putString("last_order", arr.toString()).apply()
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
