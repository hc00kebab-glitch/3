package jp.carloc.overlay

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.PixelFormat
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.LayoutInflater
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.ProgressBar
import android.widget.TextView
import androidx.core.app.NotificationCompat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class OverlayService : Service() {

private lateinit var windowManager: WindowManager
private lateinit var audioManager: AudioManager
private lateinit var connectivityManager: ConnectivityManager

private var rootView: View? = null
private var miniLayout: View? = null
private var mediumLayout: View? = null
private var fullLayout: View? = null

private var mode = "mini" // mini | medium | full
private var batteryPct = 100
private var isCharging = false
private var isMuted = false
private var lastNonZeroVolume = 5

private val handler = Handler(Looper.getMainLooper())
private val clockRunnable = object : Runnable {
    override fun run() {
        updateUI()
        handler.postDelayed(this, 5000)
    }
}

private val batteryReceiver = object : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        if (intent == null) return
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        if (level >= 0 && scale > 0) {
            batteryPct = (level * 100 / scale)
        }
        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        val plugged = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0)
        isCharging = plugged != 0 || status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL
        updateUI()
    }
}

override fun onCreate() {
    super.onCreate()
    windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
    audioManager = getSystemService(AUDIO_SERVICE) as AudioManager
    connectivityManager = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager

    startForegroundNotification()
    setupOverlay()
    registerReceiver(batteryReceiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    handler.post(clockRunnable)
}

private fun startForegroundNotification() {
    val channelId = "carloc_overlay_channel"
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        val channel = NotificationChannel(
            channelId,
            "車載端末メニュー常駐",
            NotificationManager.IMPORTANCE_LOW
        )
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(channel)
    }
    val notification: Notification = NotificationCompat.Builder(this, channelId)
        .setContentTitle("車載端末メニュー")
        .setContentText("オーバーレイ表示中")
        .setSmallIcon(android.R.drawable.ic_menu_mylocation)
        .setOngoing(true)
        .build()
    startForeground(1, notification)
}

private fun setupOverlay() {
    val inflater = LayoutInflater.from(this)
    rootView = inflater.inflate(R.layout.overlay_root, null)

    miniLayout = rootView?.findViewById(R.id.overlayMini)
    mediumLayout = rootView?.findViewById(R.id.overlayMedium)
    fullLayout = rootView?.findViewById(R.id.overlayFull)

    // 最小表示タップで中くらいへ
    miniLayout?.setOnClickListener { setMode("medium") }

    // 中パネル操作
    rootView?.findViewById<Button>(R.id.btnMedTether)?.setOnClickListener {
        // Android 11ではテザリング設定画面を直接開く
        openIntent(Intent(Settings.ACTION_WIRELESS_SETTINGS))
    }
    rootView?.findViewById<Button>(R.id.btnVolDown)?.setOnClickListener { adjustVolume(-1) }
    rootView?.findViewById<Button>(R.id.btnVolUp)?.setOnClickListener { adjustVolume(1) }
    rootView?.findViewById<Button>(R.id.btnMedMute)?.setOnClickListener { toggleMute() }
    rootView?.findViewById<Button>(R.id.btnMedMenu)?.setOnClickListener { setMode("full") }
    rootView?.findViewById<Button>(R.id.btnMedBack)?.setOnClickListener { setMode("mini") }

    // フルスクリーンメニュー操作
    rootView?.findViewById<Button>(R.id.btnFullMap)?.setOnClickListener { setMode("mini") }
    rootView?.findViewById<Button>(R.id.btnFullRadio)?.setOnClickListener {
        val discordIntent = packageManager.getLaunchIntentForPackage("com.discord")
        if (discordIntent != null) {
            openIntent(discordIntent)
        } else {
            openIntent(Intent(Intent.ACTION_VIEW, Uri.parse("discord://")))
        }
        setMode("mini")
    }
    rootView?.findViewById<Button>(R.id.btnFullBrowser)?.setOnClickListener {
        openIntent(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.google.com")))
        setMode("mini")
    }
    rootView?.findViewById<Button>(R.id.btnFullPhone)?.setOnClickListener {
        openIntent(Intent(Intent.ACTION_DIAL))
        setMode("mini")
    }
    rootView?.findViewById<Button>(R.id.btnFullFuel)?.setOnClickListener {
        val calcIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_CALCULATOR)
        openIntent(calcIntent)
        setMode("mini")
    }
    rootView?.findViewById<Button>(R.id.btnFullSettings)?.setOnClickListener {
        openIntent(Intent(Settings.ACTION_SETTINGS))
        setMode("mini")
    }
    rootView?.findViewById<Button>(R.id.btnFullMute)?.setOnClickListener { toggleMute() }
    rootView?.findViewById<Button>(R.id.btnFullExit)?.setOnClickListener {
        stopSelf()
    }
    rootView?.findViewById<Button>(R.id.btnFullCurrent)?.setOnClickListener { setMode("mini") }
    rootView?.findViewById<Button>(R.id.btnFullBack)?.setOnClickListener { setMode("medium") }

    windowManager.addView(rootView, buildLayoutParams("mini"))
    setMode("mini")
}

private fun buildLayoutParams(targetMode: String): WindowManager.LayoutParams {
    val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
    } else {
        @Suppress("DEPRECATION")
        WindowManager.LayoutParams.TYPE_PHONE
    }

    val params = when (targetMode) {
        "full" -> WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.CENTER
        }
        "medium" -> WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = 210
        }
        else -> WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT
        ).apply {
            // Googleマップ上部グリーン案内バナーの右下付近
            gravity = Gravity.TOP or Gravity.END
            x = 12
            y = 200
        }
    }
    return params
}

private fun setMode(newMode: String) {
    mode = newMode
    miniLayout?.visibility = if (mode == "mini") View.VISIBLE else View.GONE
    mediumLayout?.visibility = if (mode == "medium") View.VISIBLE else View.GONE
    fullLayout?.visibility = if (mode == "full") View.VISIBLE else View.GONE

    rootView?.let {
        windowManager.updateViewLayout(it, buildLayoutParams(mode))
    }
    updateUI()
}

private fun isNetworkConnected(): Boolean {
    val network = connectivityManager.activeNetwork ?: return false
    val caps = connectivityManager.getNetworkCapabilities(network) ?: return false
    return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
}

private fun adjustVolume(direction: Int) {
    val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
    val curVol = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
    val nextVol = (curVol + direction).coerceIn(0, maxVol)
    audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, nextVol, 0)
    if (nextVol > 0) {
        isMuted = false
        lastNonZeroVolume = nextVol
    } else {
        isMuted = true
    }
    updateUI()
}

private fun toggleMute() {
    val curVol = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
    if (!isMuted && curVol > 0) {
        lastNonZeroVolume = curVol
        audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0)
        isMuted = true
    } else {
        val restore = if (lastNonZeroVolume > 0) lastNonZeroVolume else 5
        audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, restore, 0)
        isMuted = false
    }
    updateUI()
}

private fun updateUI() {
    val connected = isNetworkConnected()
    val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
    val curVol = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
    val volPct = (curVol * 100) / maxVol
    val mutedNow = isMuted || curVol == 0

    // 最小表示更新
    rootView?.findViewById<TextView>(R.id.tvMiniTether)?.apply {
        text = if (connected) "通信：中継" else "通信：切断"
        setTextColor(Color.parseColor(if (connected) "#4ADE80" else "#F87171"))
    }
    rootView?.findViewById<TextView>(R.id.tvMiniVol)?.apply {
        text = if (mutedNow) "音量：消音" else "音量：${volPct}%"
        setTextColor(Color.parseColor(if (mutedNow) "#FCA5A5" else "#FFFFFF"))
    }
    rootView?.findViewById<TextView>(R.id.tvMiniPower)?.apply {
        text = if (isCharging) "電源：外部接続" else "電源：内部駆動"
        setTextColor(Color.parseColor(if (isCharging) "#FDE68A" else "#E2E8F0"))
    }

    // 中パネル更新
    rootView?.findViewById<TextView>(R.id.tvMedTether)?.apply {
        text = if (connected) "通信：中継" else "通信：切断"
        setTextColor(Color.parseColor(if (connected) "#4ADE80" else "#F87171"))
    }
    rootView?.findViewById<TextView>(R.id.tvMedVol)?.text = if (mutedNow) "消音" else "${volPct}%"
    rootView?.findViewById<ProgressBar>(R.id.pbMedVol)?.progress = if (mutedNow) 0 else volPct
    rootView?.findViewById<Button>(R.id.btnMedMute)?.text = if (mutedNow) "消音解除" else "消音"

    rootView?.findViewById<TextView>(R.id.tvMedPower)?.text =
        if (isCharging) "外部電源：接続中（充電中）" else "外部電源：未接続（バッテリー駆動）"
    rootView?.findViewById<TextView>(R.id.tvMedBatteryPct)?.text = "${batteryPct}%"
    rootView?.findViewById<ProgressBar>(R.id.pbMedPower)?.progress = batteryPct

    // フルスクリーン更新
    val timeStr = SimpleDateFormat("HH:mm", Locale.JAPAN).format(Date())
    rootView?.findViewById<TextView>(R.id.tvFullClock)?.text = timeStr
    rootView?.findViewById<Button>(R.id.btnFullMute)?.apply {
        text = if (mutedNow) "消音中" else "消音"
        setBackgroundResource(if (mutedNow) R.drawable.carloc_btn_red else R.drawable.carloc_btn)
    }
}

private fun openIntent(intent: Intent) {
    try {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    } catch (_: Exception) {
    }
}

override fun onDestroy() {
    super.onDestroy()
    handler.removeCallbacks(clockRunnable)
    try {
        unregisterReceiver(batteryReceiver)
    } catch (_: Exception) {
    }
    rootView?.let {
        windowManager.removeView(it)
        rootView = null
    }
}

override fun onBind(intent: Intent?): IBinder? = null


}
