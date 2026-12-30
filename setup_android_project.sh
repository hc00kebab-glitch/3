#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================

# 車載端末風 Googleマップ オーバーレイアプリ (Android 11 / Kotlin)

# GitHub Actions 自動APKビルド用プロジェクト生成スクリプト

# 使い方:

1. 空のディレクトリ（またはGitHubリポジトリ）で実行:

bash setup_android_project.sh

2. GitHubへ push すると Actions タブで自動的に Debug APK がビルドされます

# ==============================================================================

mkdir -p .github/workflows
mkdir -p app/src/main/java/jp/carloc/overlay
mkdir -p app/src/main/res/layout
mkdir -p app/src/main/res/drawable
mkdir -p app/src/main/res/values

------------------------------------------------------------------------------

1. GitHub Actions ワークフロー (.github/workflows/build.yml)

------------------------------------------------------------------------------

cat <<'EOF' > .github/workflows/build.yml
name: Build Android APK

on:
push:
branches: [ "main", "master" ]
workflow_dispatch:

jobs:
build:
runs-on: ubuntu-latest
steps:
- name: Checkout repository
uses: actions/checkout@v4

  - name: Set up JDK 17
    uses: actions/setup-java@v4
    with:
      java-version: '17'
      distribution: 'temurin'

  - name: Set up Android SDK
    uses: android-actions/setup-android@v3

  - name: Setup Gradle
    uses: gradle/actions/setup-gradle@v4
    with:
      gradle-version: '8.7'

  - name: Build Debug APK
    run: gradle assembleDebug --no-daemon --stacktrace

  - name: Upload APK artifact
    uses: actions/upload-artifact@v4
    with:
      name: carloc-overlay-debug-apk
      path: app/build/outputs/apk/debug/app-debug.apk


EOF

------------------------------------------------------------------------------

2. Gradle ルート設定

------------------------------------------------------------------------------

cat <<'EOF' > settings.gradle.kts
pluginManagement {
repositories {
google()
mavenCentral()
gradlePluginPortal()
}
}
dependencyResolutionManagement {
repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
repositories {
google()
mavenCentral()
}
}
rootProject.name = "CarlocOverlay"
include(":app")
EOF

cat <<'EOF' > build.gradle.kts
plugins {
id("com.android.application") version "8.5.2" apply false
id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}
EOF

cat <<'EOF' > gradle.properties
org.gradle.jvmargs=-Xmx2048m -Dfile.encoding=UTF-8
android.useAndroidX=true
android.nonTransitiveRClass=true
EOF

------------------------------------------------------------------------------

3. app/build.gradle.kts

------------------------------------------------------------------------------

cat <<'EOF' > app/build.gradle.kts
plugins {
id("com.android.application")
id("org.jetbrains.kotlin.android")
}

android {
namespace = "jp.carloc.overlay"
compileSdk = 34

defaultConfig {
    applicationId = "jp.carloc.overlay"
    minSdk = 26
    targetSdk = 30 // Android 11 ターゲット
    versionCode = 1
    versionName = "1.0"
}

buildTypes {
    release {
        isMinifyEnabled = false
        proguardFiles(
            getDefaultProguardFile("proguard-android-optimize.txt"),
            "proguard-rules.pro"
        )
    }
}

compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlinOptions {
    jvmTarget = "17"
}


}

dependencies {
implementation("androidx.core:core-ktx:1.12.0")
implementation("androidx.appcompat:appcompat:1.6.1")
implementation("com.google.android.material:material:1.11.0")
}
EOF

------------------------------------------------------------------------------

4. AndroidManifest.xml

------------------------------------------------------------------------------

cat <<'EOF' > app/src/main/AndroidManifest.xml

<uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
<uses-permission android:name="android.permission.ACCESS_WIFI_STATE" />

<application
    android:allowBackup="true"
    android:label="車載端末メニュー"
    android:supportsRtl="true"
    android:theme="@style/Theme.AppCompat.Light.NoActionBar">

    <activity
        android:name=".MainActivity"
        android:exported="true">
        <intent-filter>
            <action android:name="android.intent.action.MAIN" />
            <category android:name="android.intent.category.LAUNCHER" />
        </intent-filter>
    </activity>

    <service
        android:name=".OverlayService"
        android:enabled="true"
        android:exported="false"
        android:foregroundServiceType="specialUse" />
</application>


------------------------------------------------------------------------------

5. MainActivity.kt (オーバーレイ権限確認・サービス起動)

------------------------------------------------------------------------------

cat <<'EOF' > app/src/main/java/jp/carloc/overlay/MainActivity.kt
package jp.carloc.overlay

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.widget.Button
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity

class MainActivity : AppCompatActivity() {

private val OVERLAY_REQ_CODE = 1001

override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    setContentView(R.layout.activity_main)

    val statusText = findViewById<TextView>(R.id.statusText)
    val btnStart = findViewById<Button>(R.id.btnStartOverlay)
    val btnStop = findViewById<Button>(R.id.btnStopOverlay)

    btnStart.setOnClickListener {
        if (!Settings.canDrawOverlays(this)) {
            statusText.text = "「他のアプリの上に重ねて表示」を許可してください"
            val intent = Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:$packageName")
            )
            startActivityForResult(intent, OVERLAY_REQ_CODE)
        } else {
            startOverlayService()
            finish()
        }
    }

    btnStop.setOnClickListener {
        stopService(Intent(this, OverlayService::class.java))
        statusText.text = "オーバーレイを停止しました"
    }
}

override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
    super.onActivityResult(requestCode, resultCode, data)
    if (requestCode == OVERLAY_REQ_CODE && Settings.canDrawOverlays(this)) {
        startOverlayService()
        finish()
    }
}

private fun startOverlayService() {
    val intent = Intent(this, OverlayService::class.java)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        startForegroundService(intent)
    } else {
        startService(intent)
    }
}


}
EOF

------------------------------------------------------------------------------

6. OverlayService.kt (最小 / 中くらい / フルスクリーン 3段階オーバーレイ)

------------------------------------------------------------------------------

cat <<'EOF' > app/src/main/java/jp/carloc/overlay/OverlayService.kt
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
EOF

------------------------------------------------------------------------------

7. Drawableリソース (実機カーロケ風 青画面＋白外枠＋クリーム立体ボタン)

------------------------------------------------------------------------------

cat <<'EOF' > app/src/main/res/drawable/carloc_shell_bg.xml

cat <<'EOF' > app/src/main/res/drawable/carloc_full_bg.xml

cat <<'EOF' > app/src/main/res/drawable/carloc_inner_box.xml

cat <<'EOF' > app/src/main/res/drawable/carloc_btn.xml

cat <<'EOF' > app/src/main/res/drawable/carloc_btn_red.xml

------------------------------------------------------------------------------

8. レイアウト XML (activity_main.xml / overlay_root.xml)

------------------------------------------------------------------------------

cat <<'EOF' > app/src/main/res/layout/activity_main.xml

<TextView
    android:layout_width="wrap_content"
    android:layout_height="wrap_content"
    android:text="車載端末メニュー"
    android:textColor="#FFFFFF"
    android:textSize="22sp"
    android:textStyle="bold" />

<TextView
    android:id="@+id/statusText"
    android:layout_width="wrap_content"
    android:layout_height="wrap_content"
    android:layout_marginTop="12dp"
    android:text="Googleマップ上に重ねて表示します"
    android:textColor="#DBEAFE"
    android:textSize="14sp" />

<Button
    android:id="@+id/btnStartOverlay"
    android:layout_width="match_parent"
    android:layout_height="56dp"
    android:layout_marginTop="28dp"
    android:background="@drawable/carloc_btn"
    android:text="オーバーレイ起動"
    android:textColor="#111111"
    android:textSize="18sp"
    android:textStyle="bold" />

<Button
    android:id="@+id/btnStopOverlay"
    android:layout_width="match_parent"
    android:layout_height="50dp"
    android:layout_marginTop="14dp"
    android:background="@drawable/carloc_btn_red"
    android:text="停止"
    android:textColor="#4F0D0D"
    android:textSize="16sp"
    android:textStyle="bold" />


cat <<'EOF' > app/src/main/res/layout/overlay_root.xml

<!-- 1. 最小表示（緑バナー右下） -->
<LinearLayout
    android:id="@+id/overlayMini"
    android:layout_width="wrap_content"
    android:layout_height="wrap_content"
    android:background="@drawable/carloc_shell_bg"
    android:orientation="vertical"
    android:padding="8dp">

    <TextView
        android:id="@+id/tvMiniTether"
        android:layout_width="wrap_content"
        android:layout_height="wrap_content"
        android:text="通信：中継"
        android:textColor="#4ADE80"
        android:textSize="12sp"
        android:textStyle="bold" />

    <TextView
        android:id="@+id/tvMiniVol"
        android:layout_width="wrap_content"
        android:layout_height="wrap_content"
        android:layout_marginTop="2dp"
        android:text="音量：60%"
        android:textColor="#FFFFFF"
        android:textSize="12sp"
        android:textStyle="bold" />

    <TextView
        android:id="@+id/tvMiniPower"
        android:layout_width="wrap_content"
        android:layout_height="wrap_content"
        android:layout_marginTop="2dp"
        android:text="電源：外部接続"
        android:textColor="#FDE68A"
        android:textSize="12sp"
        android:textStyle="bold" />
</LinearLayout>

<!-- 2. 中くらい（クイック操作パネル） -->
<LinearLayout
    android:id="@+id/overlayMedium"
    android:layout_width="match_parent"
    android:layout_height="wrap_content"
    android:layout_marginHorizontal="10dp"
    android:background="@drawable/carloc_shell_bg"
    android:orientation="vertical"
    android:padding="12dp"
    android:visibility="gone">

    <TextView
        android:layout_width="wrap_content"
        android:layout_height="wrap_content"
        android:text="車載端末メニュー"
        android:textColor="#FFFFFF"
        android:textSize="15sp"
        android:textStyle="bold" />

    <!-- テザリング -->
    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="wrap_content"
        android:layout_marginTop="8dp"
        android:background="@drawable/carloc_inner_box"
        android:gravity="center_vertical"
        android:orientation="horizontal"
        android:padding="10dp">

        <TextView
            android:id="@+id/tvMedTether"
            android:layout_width="0dp"
            android:layout_height="wrap_content"
            android:layout_weight="1"
            android:text="通信：中継"
            android:textColor="#4ADE80"
            android:textSize="14sp"
            android:textStyle="bold" />

        <Button
            android:id="@+id/btnMedTether"
            android:layout_width="wrap_content"
            android:layout_height="40dp"
            android:background="@drawable/carloc_btn"
            android:paddingHorizontal="12dp"
            android:text="通信設定"
            android:textColor="#111111"
            android:textStyle="bold" />
    </LinearLayout>

    <!-- 音量調整 -->
    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="wrap_content"
        android:layout_marginTop="8dp"
        android:background="@drawable/carloc_inner_box"
        android:orientation="vertical"
        android:padding="10dp">

        <LinearLayout
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:orientation="horizontal">
            <TextView
                android:layout_width="0dp"
                android:layout_height="wrap_content"
                android:layout_weight="1"
                android:text="音量調整（メディア）"
                android:textColor="#E2E8F0"
                android:textSize="12sp"
                android:textStyle="bold" />
            <TextView
                android:id="@+id/tvMedVol"
                android:layout_width="wrap_content"
                android:layout_height="wrap_content"
                android:text="60%"
                android:textColor="#FFFFFF"
                android:textSize="13sp"
                android:textStyle="bold" />
        </LinearLayout>

        <ProgressBar
            android:id="@+id/pbMedVol"
            style="?android:attr/progressBarStyleHorizontal"
            android:layout_width="match_parent"
            android:layout_height="12dp"
            android:layout_marginVertical="6dp"
            android:max="100"
            android:progress="60" />

        <LinearLayout
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:orientation="horizontal">
            <Button
                android:id="@+id/btnVolDown"
                android:layout_width="0dp"
                android:layout_height="40dp"
                android:layout_marginEnd="6dp"
                android:layout_weight="1"
                android:background="@drawable/carloc_btn"
                android:text="－"
                android:textColor="#111111"
                android:textStyle="bold" />
            <Button
                android:id="@+id/btnVolUp"
                android:layout_width="0dp"
                android:layout_height="40dp"
                android:layout_marginEnd="6dp"
                android:layout_weight="1"
                android:background="@drawable/carloc_btn"
                android:text="＋"
                android:textColor="#111111"
                android:textStyle="bold" />
            <Button
                android:id="@+id/btnMedMute"
                android:layout_width="0dp"
                android:layout_height="40dp"
                android:layout_weight="1.2"
                android:background="@drawable/carloc_btn"
                android:text="消音"
                android:textColor="#111111"
                android:textStyle="bold" />
        </LinearLayout>
    </LinearLayout>

    <!-- 電源詳細 -->
    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="wrap_content"
        android:layout_marginTop="8dp"
        android:background="@drawable/carloc_inner_box"
        android:orientation="vertical"
        android:padding="10dp">

        <LinearLayout
            android:layout_width="match_parent"
            android:layout_height="wrap_content"
            android:orientation="horizontal">
            <TextView
                android:id="@+id/tvMedPower"
                android:layout_width="0dp"
                android:layout_height="wrap_content"
                android:layout_weight="1"
                android:text="外部電源：接続中（充電中）"
                android:textColor="#FDE68A"
                android:textSize="12sp"
                android:textStyle="bold" />
            <TextView
                android:id="@+id/tvMedBatteryPct"
                android:layout_width="wrap_content"
                android:layout_height="wrap_content"
                android:text="100%"
                android:textColor="#FFFFFF"
                android:textSize="15sp"
                android:textStyle="bold" />
        </LinearLayout>

        <ProgressBar
            android:id="@+id/pbMedPower"
            style="?android:attr/progressBarStyleHorizontal"
            android:layout_width="match_parent"
            android:layout_height="10dp"
            android:layout_marginTop="6dp"
            android:max="100"
            android:progress="100" />
    </LinearLayout>

    <!-- 下部アクション -->
    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="wrap_content"
        android:layout_marginTop="10dp"
        android:orientation="horizontal">
        <Button
            android:id="@+id/btnMedMenu"
            android:layout_width="0dp"
            android:layout_height="44dp"
            android:layout_marginEnd="6dp"
            android:layout_weight="1"
            android:background="@drawable/carloc_btn"
            android:text="メニュー"
            android:textColor="#111111"
            android:textStyle="bold" />
        <Button
            android:id="@+id/btnMedBack"
            android:layout_width="0dp"
            android:layout_height="44dp"
            android:layout_weight="1"
            android:background="@drawable/carloc_btn"
            android:text="戻る"
            android:textColor="#111111"
            android:textStyle="bold" />
    </LinearLayout>
</LinearLayout>

<!-- 3. フルスクリーンメニュー（白縁なし・縦4×横2） -->
<LinearLayout
    android:id="@+id/overlayFull"
    android:layout_width="match_parent"
    android:layout_height="match_parent"
    android:background="@drawable/carloc_full_bg"
    android:orientation="vertical"
    android:padding="14dp"
    android:visibility="gone">

    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="wrap_content"
        android:orientation="horizontal"
        android:paddingBottom="8dp">
        <TextView
            android:layout_width="0dp"
            android:layout_height="wrap_content"
            android:layout_weight="1"
            android:text="車載端末メニュー"
            android:textColor="#FFFFFF"
            android:textSize="16sp"
            android:textStyle="bold" />
        <TextView
            android:id="@+id/tvFullClock"
            android:layout_width="wrap_content"
            android:layout_height="wrap_content"
            android:text="--:--"
            android:textColor="#FFFFFF"
            android:textSize="15sp"
            android:textStyle="bold" />
    </LinearLayout>

    <GridLayout
        android:layout_width="match_parent"
        android:layout_height="0dp"
        android:layout_weight="1"
        android:background="@drawable/carloc_inner_box"
        android:columnCount="2"
        android:padding="12dp"
        android:rowCount="4">

        <Button
            android:id="@+id/btnFullMap"
            android:layout_width="0dp"
            android:layout_height="0dp"
            android:layout_rowWeight="1"
            android:layout_columnWeight="1"
            android:layout_margin="8dp"
            android:background="@drawable/carloc_btn"
            android:text="地図"
            android:textColor="#111111"
            android:textSize="22sp"
            android:textStyle="bold" />

        <Button
            android:id="@+id/btnFullRadio"
            android:layout_width="0dp"
            android:layout_height="0dp"
            android:layout_rowWeight="1"
            android:layout_columnWeight="1"
            android:layout_margin="8dp"
            android:background="@drawable/carloc_btn"
            android:text="無線"
            android:textColor="#111111"
            android:textSize="22sp"
            android:textStyle="bold" />

        <Button
            android:id="@+id/btnFullBrowser"
            android:layout_width="0dp"
            android:layout_height="0dp"
            android:layout_rowWeight="1"
            android:layout_columnWeight="1"
            android:layout_margin="8dp"
            android:background="@drawable/carloc_btn"
            android:text="通信"
            android:textColor="#111111"
            android:textSize="22sp"
            android:textStyle="bold" />

        <Button
            android:id="@+id/btnFullPhone"
            android:layout_width="0dp"
            android:layout_height="0dp"
            android:layout_rowWeight="1"
            android:layout_columnWeight="1"
            android:layout_margin="8dp"
            android:background="@drawable/carloc_btn"
            android:text="電話"
            android:textColor="#111111"
            android:textSize="22sp"
            android:textStyle="bold" />

        <Button
            android:id="@+id/btnFullFuel"
            android:layout_width="0dp"
            android:layout_height="0dp"
            android:layout_rowWeight="1"
            android:layout_columnWeight="1"
            android:layout_margin="8dp"
            android:background="@drawable/carloc_btn"
            android:text="給油"
            android:textColor="#111111"
            android:textSize="22sp"
            android:textStyle="bold" />

        <Button
            android:id="@+id/btnFullSettings"
            android:layout_width="0dp"
            android:layout_height="0dp"
            android:layout_rowWeight="1"
            android:layout_columnWeight="1"
            android:layout_margin="8dp"
            android:background="@drawable/carloc_btn"
            android:text="設定"
            android:textColor="#111111"
            android:textSize="22sp"
            android:textStyle="bold" />

        <Button
            android:id="@+id/btnFullMute"
            android:layout_width="0dp"
            android:layout_height="0dp"
            android:layout_rowWeight="1"
            android:layout_columnWeight="1"
            android:layout_margin="8dp"
            android:background="@drawable/carloc_btn"
            android:text="消音"
            android:textColor="#111111"
            android:textSize="22sp"
            android:textStyle="bold" />

        <Button
            android:id="@+id/btnFullExit"
            android:layout_width="0dp"
            android:layout_height="0dp"
            android:layout_rowWeight="1"
            android:layout_columnWeight="1"
            android:layout_margin="8dp"
            android:background="@drawable/carloc_btn_red"
            android:text="終了"
            android:textColor="#4F0D0D"
            android:textSize="22sp"
            android:textStyle="bold" />
    </GridLayout>

    <!-- 下部フッター（上の余白広め＋大きめ現在地/戻る＋中央FZ-N1） -->
    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="wrap_content"
        android:layout_marginTop="20dp"
        android:gravity="center_vertical"
        android:orientation="horizontal"
        android:paddingTop="12dp">

        <Button
            android:id="@+id/btnFullCurrent"
            android:layout_width="wrap_content"
            android:layout_height="48dp"
            android:background="@drawable/carloc_btn"
            android:minWidth="96dp"
            android:paddingHorizontal="18dp"
            android:text="現在地"
            android:textColor="#111111"
            android:textSize="15sp"
            android:textStyle="bold" />

        <TextView
            android:layout_width="0dp"
            android:layout_height="wrap_content"
            android:layout_weight="1"
            android:gravity="center"
            android:text="車載端末 FZ-N1"
            android:textColor="#DBEAFE"
            android:textSize="11sp"
            android:textStyle="bold" />

        <Button
            android:id="@+id/btnFullBack"
            android:layout_width="wrap_content"
            android:layout_height="48dp"
            android:background="@drawable/carloc_btn"
            android:minWidth="96dp"
            android:paddingHorizontal="18dp"
            android:text="戻る"
            android:textColor="#111111"
            android:textSize="15sp"
            android:textStyle="bold" />
    </LinearLayout>
</LinearLayout>


echo "完了しました！このまま GitHub に push すると Actions タブから APK をダウンロードできます。"
