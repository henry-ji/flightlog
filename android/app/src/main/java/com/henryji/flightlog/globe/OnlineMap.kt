@file:Suppress("DEPRECATION")
package com.henryji.flightlog.globe

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.*
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.henryji.flightlog.core.*
import org.json.*
import org.maplibre.android.MapLibre
import org.maplibre.android.annotations.*
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.*
import kotlin.math.*

val themes=listOf("航迹地球 · 离线","暗色航图","卫星影像","街道地图")
fun credit(mode:Int)=if(mode==2) "Esri, Maxar, Earthstar Geographics" else "Esri, HERE, Garmin, © OpenStreetMap"
private fun style(mode:Int):String {
    val layers=JSONArray()
    val sources=JSONObject()
    val services=when(mode) {
        1 -> listOf("Canvas/World_Dark_Gray_Base","Canvas/World_Dark_Gray_Reference")
        2 -> listOf("World_Imagery","Reference/World_Boundaries_and_Places")
        else -> listOf("World_Street_Map")
    }
    for((i,name) in services.withIndex()) {
        val id="tile$i"
        val url="https://server.arcgisonline.com/ArcGIS/rest/services/$name/MapServer/tile/{z}/{y}/{x}"
        sources.put(id,JSONObject().put("tiles",JSONArray().put(url)).put("type","raster")
            .put("attribution",credit(mode)).put("tileSize",256).put("maxzoom",if(mode==1) 16 else 19))
        layers.put(JSONObject().put("id",id).put("type","raster").put("source",id))
    }
    return JSONObject().put("version",8).put("sources",sources).put("layers",layers).toString()
}

// Split the great circle at the antimeridian so the renderer never draws across the full map.
fun segments(a:Vec,b:Vec):List<List<LatLng>> {
    val parts=mutableListOf(mutableListOf<LatLng>())
    for(v in a.arc(b)) {
        val p=LatLng(Math.toDegrees(asin(v.z.coerceIn(-1.0,1.0))).coerceIn(-85.0,85.0),Math.toDegrees(atan2(v.y,v.x)))
        val last=parts.last().lastOrNull()
        if(last!=null && abs(last.longitude-p.longitude)>180) {
            val edge=if(last.longitude>0) 180.0 else -180.0
            val delta=p.longitude+2*edge-last.longitude
            val lat=if(abs(delta)<1e-8) p.latitude else last.latitude+(p.latitude-last.latitude)*(edge-last.longitude)/delta
            parts.last().add(LatLng(lat,edge))
            parts.add(mutableListOf(LatLng(lat,-edge)))
        }
        parts.last().add(p)
    }
    return parts
}

@Composable fun OnlineMap(mode:Int,book:Book,rows:List<Flight>,camera:Camera,moving:(Boolean)->Unit,move:(Camera)->Unit,open:(List<Flight>)->Unit) {
    val context=LocalContext.current
    val owner=LocalLifecycleOwner.current

    val motion by rememberUpdatedState(moving)
    val select by rememberUpdatedState(open)
    val update by rememberUpdatedState(move)
    val density=context.resources.displayMetrics.density
    var ready by remember { mutableStateOf<MapLibreMap?>(null) }
    var last by remember { mutableStateOf<Camera?>(null) }
    val factor=2*PI*.445*min(context.resources.configuration.screenWidthDp,context.resources.configuration.screenHeightDp)/512
    fun position(c:Camera):CameraPosition {
        val lat=c.lat.coerceIn(-85.0,85.0)
        val lon=((c.lon+540)%360)-180
        return CameraPosition.Builder().target(LatLng(lat,lon))
            .zoom(log2(factor*c.zoom/cos(Math.toRadians(lat))).coerceIn(0.0,19.0)).build()
    }
    val view=remember {
        MapLibre.getInstance(context)
        MapView(context,MapLibreMapOptions.createFromAttributes(context).camera(position(camera))).apply { onCreate(null) }
    }
    DisposableEffect(view,owner) {
        val observer=LifecycleEventObserver { _,event ->
            when(event) {
                Lifecycle.Event.ON_START -> view.onStart()
                Lifecycle.Event.ON_RESUME -> view.onResume()
                Lifecycle.Event.ON_PAUSE -> view.onPause()
                Lifecycle.Event.ON_STOP -> view.onStop()
                else -> Unit
            }
        }
        owner.lifecycle.addObserver(observer)
        view.getMapAsync { map ->
            map.uiSettings.apply {
                isRotateGesturesEnabled=false
                isTiltGesturesEnabled=false
                setLogoMargins(12,0,0,(215*density).toInt())
                setAttributionMargins((95*density).toInt(),0,0,(215*density).toInt())
            }
            map.setStyle(Style.Builder().fromJson(style(mode))) {
                ready=map
                var gesture=false
                map.addOnCameraMoveStartedListener { reason ->
                    if(reason==MapLibreMap.OnCameraMoveStartedListener.REASON_API_GESTURE) { gesture=true; motion(true) }
                }
                map.addOnCameraIdleListener {
                    if(!gesture) return@addOnCameraIdleListener
                    gesture=false
                    motion(false)
                    val pos=map.cameraPosition
                    val center=pos.target ?: return@addOnCameraIdleListener
                    val zoom=(2.0.pow(pos.zoom)*cos(Math.toRadians(center.latitude))/factor).toFloat()
                    val c=Camera(center.latitude,center.longitude,zoom.coerceIn(.72f,60f))
                    last=c
                    update(c)
                }
            }
        }
        onDispose {
            owner.lifecycle.removeObserver(observer)
            if(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) view.onPause()
            if(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) view.onStop()
            view.onDestroy()
        }
    }
    AndroidView(factory={view},modifier=Modifier.fillMaxSize())
    LaunchedEffect(ready,camera) {
        val map=ready ?: return@LaunchedEffect
        if(last!=camera) {
            map.cameraPosition=position(camera)
            last=camera
        }
    }
    LaunchedEffect(ready,rows,book) {
        val map=ready ?: return@LaunchedEffect
        map.clear()
        val groups=mutableMapOf<Long,List<Flight>>()
        for(group in rows.groupBy { it.route }.values) {
            val f=group.first()
            val a=book.airports[f.dep] ?: continue
            val b=book.airports[f.arr] ?: continue
            val color=runCatching { android.graphics.Color.parseColor(book.color(f.airline)) }.getOrDefault(0xff00aaff.toInt())
            for(points in segments(a.vector,b.vector)) {
                val line=map.addPolyline(PolylineOptions().addAll(points).color(color).width(3f))
                groups[line.id]=group
            }
        }
        map.setOnPolylineClickListener { groups[it.id]?.let(select) }
        val bitmap=Bitmap.createBitmap(40,40,Bitmap.Config.ARGB_8888)
        val paint=Paint(Paint.ANTI_ALIAS_FLAG)
        Canvas(bitmap).apply {
            paint.color=0xff1477be.toInt(); drawCircle(20f,20f,19f,paint)
            paint.color=-1; drawCircle(20f,20f,11f,paint)
        }
        val icon=IconFactory.getInstance(context).fromBitmap(bitmap)
        for(code in rows.flatMap { listOf(it.dep,it.arr) }.distinct()) {
            val a=book.airports[code] ?: continue
            map.addMarker(MarkerOptions().position(LatLng(a.lat,a.lon)).title(code).icon(icon))
        }
        map.setOnMarkerClickListener { m -> select(rows.filter { it.dep==m.title || it.arr==m.title }); true }
    }
}
