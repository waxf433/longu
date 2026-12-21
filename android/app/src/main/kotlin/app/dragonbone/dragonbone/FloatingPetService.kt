package app.dragonbone.dragonbone

import android.app.Service
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.os.Build
import android.os.IBinder
import android.view.Gravity
import android.view.MotionEvent
import android.view.WindowManager
import android.widget.TextView

class FloatingPetService : Service() {
    private lateinit var windowManager: WindowManager
    private var petView: TextView? = null

    override fun onCreate() {
        super.onCreate()
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        showPet()
    }

    private fun showPet() {
        if (petView != null) return
        val view = TextView(this).apply {
            text = "龙\n骨"
            textSize = 18f
            gravity = Gravity.CENTER
            setTextColor(Color.rgb(247, 246, 240))
            setTypeface(typeface, Typeface.BOLD)
            setBackgroundColor(Color.rgb(82, 120, 107))
            elevation = 12f
        }
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val params = WindowManager.LayoutParams(
            dp(64), dp(64), type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = dp(24)
            y = dp(180)
        }
        view.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    view.tag = floatArrayOf(event.rawX - params.x, event.rawY - params.y)
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val origin = view.tag as? FloatArray ?: return@setOnTouchListener false
                    params.x = (event.rawX - origin[0]).toInt().coerceAtLeast(0)
                    params.y = (event.rawY - origin[1]).toInt().coerceAtLeast(0)
                    windowManager.updateViewLayout(view, params)
                    true
                }
                else -> true
            }
        }
        windowManager.addView(view, params)
        petView = view
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    override fun onDestroy() {
        petView?.let { windowManager.removeView(it) }
        petView = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
