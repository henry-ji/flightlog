package com.henryji.flightlog.ui

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalConfiguration
import kotlinx.coroutines.*
import kotlin.coroutines.resume
import kotlin.math.roundToInt

/** Pixels belong to the Activity, never to the Dialog painting the lens. */
class Backdrop(val near:Bitmap, val soft:Bitmap, val x:Int, val y:Int, val width:Int, val height:Int)
val Scene=compositionLocalOf<Backdrop?> { null }

private fun View.surface():SurfaceView? {
    if(this is SurfaceView && isShown && holder.surface.isValid) return this
    if(this is ViewGroup) for(i in 0 until childCount) getChildAt(i).surface()?.let { return it }
    return null
}

private suspend fun copyPixels(activity:Activity,view:SurfaceView?,w:Int,h:Int):Bitmap? =
    suspendCancellableCoroutine { continuation ->
        val dest=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888)
        val listener=PixelCopy.OnPixelCopyFinishedListener {
            continuation.resume(if(it==PixelCopy.SUCCESS) dest else null)
        }
        val handler=Handler(Looper.getMainLooper())
        try {
            if(view==null) PixelCopy.request(activity.window,dest,listener,handler)
            else PixelCopy.request(view,dest,listener,handler)
        } catch(_:IllegalArgumentException) { continuation.resume(null) }
    }

// Two separable running sums on a downsampled image. Cost is independent of blur radius.
internal fun frost(pixels:IntArray,w:Int,h:Int,radius:Int) {
    val tmp=IntArray(pixels.size)
    fun pass(src:IntArray,dst:IntArray,length:Int,lines:Int,step:Int,stride:Int) {
        val n=radius*2+1
        for(line in 0 until lines) {
            val base=line*stride
            var r=0; var g=0; var b=0
            for(i in -radius..radius) {
                val c=src[base+i.coerceIn(0,length-1)*step]
                r+=c shr 16 and 255; g+=c shr 8 and 255; b+=c and 255
            }
            for(i in 0 until length) {
                dst[base+i*step]=0xff000000.toInt() or ((r/n) shl 16) or ((g/n) shl 8) or (b/n)
                val a=src[base+(i-radius).coerceAtLeast(0)*step]
                val z=src[base+(i+radius+1).coerceAtMost(length-1)*step]
                r+=(z shr 16 and 255)-(a shr 16 and 255)
                g+=(z shr 8 and 255)-(a shr 8 and 255)
                b+=(z and 255)-(a and 255)
            }
        }
    }
    repeat(2) {
        pass(pixels,tmp,w,h,1,w)
        pass(tmp,pixels,h,w,w,1)
    }
}

private suspend fun sample(activity:Activity,map:Boolean,overlay:Boolean):Backdrop? {
    val root=activity.window.decorView
    val width=root.width
    val height=root.height
    if(width<=0 || height<=0 || !root.isAttachedToWindow) return null
    val density=root.resources.displayMetrics.density
    val down=maxOf(3f,density*1.65f,maxOf(width,height)/700f)
    val w=(width/down).roundToInt().coerceAtLeast(1)
    val h=(height/down).roundToInt().coerceAtLeast(1)
    val origin=IntArray(2).also(root::getLocationOnScreen)
    val surface=if(map) root.surface() else null
    val ground=surface?.let {
        copyPixels(activity,it,w,h)
    }
    if(map && ground==null) return null
    val chrome=if(overlay) copyPixels(activity,null,w,h) else null
    val frame=ground ?: chrome ?: return null
    return withContext(Dispatchers.Default) {
        // The window contains a transparent hole at the SurfaceView and the Compose route overlay.
        if(ground!=null && chrome!=null) {
            val canvas=Canvas(ground)
            canvas.drawBitmap(chrome,null,Rect(0,0,w,h),Paint(Paint.FILTER_BITMAP_FLAG))
        }
        val pixels=IntArray(w*h)
        frame.getPixels(pixels,0,w,0,0,w,h)
        // Take the highest spatial frequencies out of the edge texture. Otherwise lettering
        // underneath the bevel streaks into individual coloured stems during a drag.
        frost(pixels,w,h,1)
        val near=Bitmap.createBitmap(pixels,w,h,Bitmap.Config.ARGB_8888)
        frost(pixels,w,h,((if(!overlay) 4.5f else if(map) 8.5f else 13f)*density/down).roundToInt().coerceAtLeast(2))
        frame.setPixels(pixels,0,w,0,0,w,h)
        Backdrop(near,frame,origin[0],origin[1],width,height)
    }
}

/** A bottom sheet blocks interaction below it. Cache the background, not the refracted result.
 * Refresh after layout/style changes and once the map finishes settling. */
@Composable
fun rememberBackdrop(active:Boolean,map:Boolean,revision:Any?,overlay:Boolean=true):Backdrop? {
    val activity=LocalView.current.context.let { context ->
        generateSequence(context) { (it as? android.content.ContextWrapper)?.baseContext }
            .filterIsInstance<Activity>().firstOrNull()
    }
    val configuration=LocalConfiguration.current
    val enabled=active && !Solid.current
    var scene by remember(enabled,configuration.screenWidthDp,configuration.screenHeightDp) { mutableStateOf<Backdrop?>(null) }
    LaunchedEffect(enabled,configuration,revision) {
        if(!enabled || activity==null) return@LaunchedEffect
        withFrameNanos { }
        for(wait in if(overlay) listOf(0L,360L,1200L) else listOf(120L,600L,1800L)) {
            delay(wait)
            val result=sample(activity,map,overlay)
            if(result!=null) {
                scene=result
                if(!map) break
            }
        }
    }
    return scene
}
