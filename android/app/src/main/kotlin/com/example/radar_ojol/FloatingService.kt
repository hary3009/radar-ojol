package com.example.radar_ojol

import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.IBinder
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.WindowManager
import android.widget.Button
import android.widget.Toast

class FloatingService : Service() {

    private lateinit var wm: WindowManager
    private lateinit var tombol: Button
    private lateinit var params: WindowManager.LayoutParams

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        if (!Settings.canDrawOverlays(this)) { stopSelf(); return }

        wm = getSystemService(WINDOW_SERVICE) as WindowManager
        tombol = Button(this).apply {
            text = "◎"
            textSize = 22f
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#7C3AED"))
            }
        }

        params = WindowManager.LayoutParams(
            150, 150,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = 20; y = 400
        }

        var downX = 0f; var downY = 0f; var startX = 0; var startY = 0; var gerak = false
        tombol.setOnTouchListener { _, e ->
            when (e.action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = e.rawX; downY = e.rawY
                    startX = params.x; startY = params.y; gerak = false; true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (e.rawX - downX).toInt()
                    val dy = (e.rawY - downY).toInt()
                    if (kotlin.math.abs(dx) + kotlin.math.abs(dy) > 20) gerak = true
                    params.x = startX + dx; params.y = startY + dy
                    wm.updateViewLayout(tombol, params); true
                }
                MotionEvent.ACTION_UP -> {
                    if (!gerak) tampilkanPending()
                    true
                }
                else -> false
            }
        }

        wm.addView(tombol, params)
    }

    private fun tampilkanPending() {
        val prefs = getSharedPreferences("radar", Context.MODE_PRIVATE)
        val layanan = prefs.getString("pendingLayanan", "") ?: ""
        val argo = prefs.getString("pendingArgo", "") ?: ""

        if (layanan.isEmpty()) {
            Toast.makeText(this, "Belum ada orderan kebaca", Toast.LENGTH_SHORT).show()
        } else {
            Toast.makeText(this, "$layanan • Rp$argo\nKetuk lagi buat buka RadarOjol", Toast.LENGTH_LONG).show()
            val intent = packageManager.getLaunchIntentForPackage(packageName)
            intent?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
        }
    }

    override fun onDestroy() {
        if (::tombol.isInitialized) wm.removeView(tombol)
        super.onDestroy()
    }
}
