package com.henryji.flightlog

import android.content.pm.ActivityInfo
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.Color
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.henryji.flightlog.data.FlightStore
import com.henryji.flightlog.ui.*

class MainActivity: ComponentActivity() {
    private val store by viewModels<FlightStore>()

    // Use the whole display so a narrow split-screen window cannot portrait-lock a tablet.
    private fun configureOrientation() {
        val shortSideDp = if (Build.VERSION.SDK_INT >= 30) {
            val bounds = windowManager.maximumWindowMetrics.bounds
            minOf(bounds.width(), bounds.height()) / resources.displayMetrics.density
        } else {
            resources.configuration.smallestScreenWidthDp.toFloat()
        }
        val orientation = if (shortSideDp >= 600f) ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        if (requestedOrientation != orientation) requestedOrientation = orientation
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        configureOrientation()
        enableEdgeToEdge()
        setContent {
            val english by store.english.collectAsStateWithLifecycle()
            val labels=remember { org.json.JSONObject(assets.open("en.json").bufferedReader().use { it.readText() }) }
            val appearance by store.appearance.collectAsStateWithLifecycle()
            val dark=when(appearance) { "浅色"->false; "深色"->true; else->isSystemInDarkTheme() }
            androidx.lifecycle.compose.LifecycleResumeEffect(store) {
                store.active(true)
                onPauseOrDispose { store.active(false) }
            }
            SideEffect {
                androidx.core.view.WindowCompat.getInsetsController(window,window.decorView).apply {
                    isAppearanceLightStatusBars=!dark
                    isAppearanceLightNavigationBars=!dark
                }
            }
            val solid by store.solid.collectAsStateWithLifecycle()
            val contrast=android.provider.Settings.Secure.getInt(contentResolver,"high_text_contrast_enabled",0)!=0
            val colors=if (dark) darkColorScheme(primary=Color(0xff73ccff),surface=Color(0xff102237),
                onSurface=Color.White) else lightColorScheme(primary=Color(0xff0064b4),
                surface=Color(0xfff8fcff),onSurface=Color(0xff0a213a))
            MaterialTheme(colorScheme=colors) {
                CompositionLocalProvider(English provides english, Labels provides labels, Solid provides (contrast || solid), LocalContentColor provides colors.onSurface) {
                    FlightHome(store,dark)
                }
            }
        }
    }
}
