package com.henryji.flightlog.globe

import android.content.Context
import android.graphics.BitmapFactory
import android.opengl.GLES30.*
import android.opengl.GLSurfaceView
import android.opengl.GLUtils
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.henryji.flightlog.core.*
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.*

data class Camera(val lat: Double=31.0, val lon: Double=108.0, val zoom: Float=1f) {
    val right = direction(0.0,lon+90)
    val up = direction(lat+90,lon)
    val front = direction(lat,lon)
    fun radius(w: Int,h: Int) = min(w,h)*.445f*zoom
    fun project(v: Vec,w: Int,h: Int): Offset? {
        if (front.dot(v)<0) return null
        val r = radius(w,h)
        return Offset(w/2f+r*right.dot(v).toFloat(),h/2f-r*up.dot(v).toFloat())
    }
}

private class EarthView(context: Context): GLSurfaceView(context), GLSurfaceView.Renderer {
    @Volatile var camera = Camera()
    @Volatile var light = false
    @Volatile var lenses = emptyList<Rect>()
    private var program = 0
    private var w = 0
    private var h = 0
    init {
        setEGLContextClientVersion(3)
        preserveEGLContextOnPause = true
        setRenderer(this)
        renderMode = RENDERMODE_WHEN_DIRTY
    }
    override fun onSurfaceCreated(gl: GL10?,config: EGLConfig?) {
        program = glCreateProgram()
        fun attach(type: Int, source: String) {
            val shader = glCreateShader(type)
            glShaderSource(shader,source)
            glCompileShader(shader)
            val result = IntArray(1)
            glGetShaderiv(shader,GL_COMPILE_STATUS,result,0)
            check(result[0] != 0) { glGetShaderInfoLog(shader) }
            glAttachShader(program,shader)
            glDeleteShader(shader)
        }
        attach(GL_VERTEX_SHADER,"""#version 300 es
            void main(){
                vec2 p=vec2((gl_VertexID << 1)&2,gl_VertexID&2);
                gl_Position=vec4(p*2.-1.,0.,1.);
            }
        """)
        attach(GL_FRAGMENT_SHADER,context.assets.open("globe.frag").bufferedReader().use { it.readText() })
        glLinkProgram(program)
        val buf = IntArray(1)
        glGetProgramiv(program,GL_LINK_STATUS,buf,0)
        check(buf[0]!=0) { glGetProgramInfoLog(program) }
        glUseProgram(program)
        glGetIntegerv(GL_MAX_TEXTURE_SIZE,buf,0)
        val opts = BitmapFactory.Options().apply { inSampleSize = if (buf[0]>=4096) 2 else 4 }
        val bitmap = context.assets.open("LandMask.png").use { BitmapFactory.decodeStream(it,null,opts)!! }
        glGenTextures(1,buf,0)
        glBindTexture(GL_TEXTURE_2D,buf[0])
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR_MIPMAP_LINEAR)
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE)
        GLUtils.texImage2D(GL_TEXTURE_2D,0,bitmap,0)
        bitmap.recycle()
        glGenerateMipmap(GL_TEXTURE_2D)
    }
    override fun onSurfaceChanged(gl: GL10?,width: Int,height: Int) {
        w=width; h=height
        glViewport(0,0,w,h)
    }
    override fun onDrawFrame(gl: GL10?) {
        val c = camera
        fun loc(name:String) = glGetUniformLocation(program,name)
        fun axis(name:String,v:Vec) = glUniform3f(loc(name),v.x.toFloat(),v.y.toFloat(),v.z.toFloat())
        axis("rightAxis",c.right); axis("upAxis",c.up); axis("frontAxis",c.front)
        glUniform4f(loc("viewport"),w.toFloat(),h.toFloat(),c.radius(w,h),resources.displayMetrics.density)
        glUniform1i(loc("lightMode"),if(light) 1 else 0)
        val rects=lenses
        glUniform1i(loc("lensCount"),rects.size)
        rects.forEachIndexed { index,r ->
            glUniform4f(loc("lenses[$index]"),r.center.x,r.center.y,r.width/2,r.height/2)
        }
        glDrawArrays(GL_TRIANGLES,0,3)
    }
}

@Composable
fun Earth(book: Book, flights: List<Flight>, light: Boolean, camera: Camera, lenses: List<Rect>,
          move: (Camera)->Unit, open: (List<Flight>)->Unit, highlight:String="") {
    val lightProgress=remember { androidx.compose.animation.core.Animatable(1f) }
    LaunchedEffect(highlight) {
        if(highlight.isNotBlank()) {
            lightProgress.snapTo(0f)
            lightProgress.animateTo(1f,androidx.compose.animation.core.tween(1600))
        }
    }
    val context = androidx.compose.ui.platform.LocalContext.current
    val view = remember { EarthView(context) }
    LifecycleResumeEffect(view) {
        view.onResume()
        onPauseOrDispose { view.onPause() }
    }
    AndroidView(factory={ view },modifier=Modifier.fillMaxSize()) {
        it.camera=camera; it.light=light; it.lenses=lenses; it.requestRender()
    }
    val label=remember(light) { android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
        isFakeBoldText=true
        color=if(light) 0xff08273d.toInt() else -1
    } }
    val pins = remember(flights) { flights.flatMap { listOf(it.dep,it.arr) }.distinct().mapNotNull(book.airports::get) }
    val routes = remember(flights) {
        flights.groupBy { it.route }.mapNotNull { (_,group) ->
            val f=group.first()
            val a=book.airports[f.dep] ?: return@mapNotNull null
            val b=book.airports[f.arr] ?: return@mapNotNull null
            group to a.vector.arc(b.vector)
        }
    }
    val current by rememberUpdatedState(camera)
    val select by rememberUpdatedState(open)
    Canvas(Modifier.fillMaxSize().pointerInput(Unit) {
        detectTransformGestures { _, delta, factor, _ ->
            val c=current
            val speed=57.29578/c.radius(size.width,size.height)
            move(Camera((c.lat+delta.y*speed).coerceIn(-89.9,89.9),
                (c.lon-delta.x*speed)%360,(c.zoom*factor).coerceIn(.72f,60f)))
        }
    }.pointerInput(flights) {
        detectTapGestures(onDoubleTap={ move(current.copy(zoom=(current.zoom*2).coerceAtMost(60f))) },
            onTap={ p ->
                fun distance(v: Vec) = current.project(v,size.width,size.height)?.minus(p)?.getDistance() ?: Float.MAX_VALUE
                val pin=pins.minByOrNull { distance(it.vector) }
                if (pin!=null && distance(pin.vector)<20*density)
                    select(flights.filter { it.dep==pin.code || it.arr==pin.code })
                else routes.map { (group,points) -> group to points.minOf(::distance) }
                    .minByOrNull { it.second }?.takeIf { it.second<14*density }?.let { select(it.first) }
            })
    }) {
        fun project(v:Vec) = camera.project(v,size.width.toInt(),size.height.toInt())
        for ((group,points) in routes) {
            val path=Path()
            var start=true
            for (v in points) {
                val p=project(v)
                if (p==null) { start=true; continue }
                if (start) path.moveTo(p.x,p.y) else path.lineTo(p.x,p.y)
                start=false
            }
            val code=group.first().airline
            val hex=book.color(code)
            val color=runCatching { Color(android.graphics.Color.parseColor(hex)) }.getOrDefault(Color.Cyan)
            drawPath(path,Color.White.copy(.48f),style=Stroke(3.5f*density))
            val second=runCatching { Color(android.graphics.Color.parseColor(book.color(code,true))) }.getOrNull()
            if(second==null) drawPath(path,color,style=Stroke(2*density))
            else drawPath(path,androidx.compose.ui.graphics.Brush.linearGradient(listOf(color,second),path.getBounds().topLeft,path.getBounds().bottomRight+Offset(1f,1f)),style=Stroke(2*density))
            val focused=group.find { it.id==highlight }
            if(focused!=null && lightProgress.value<1f) {
                val t=if(focused.dep==group.first().dep) lightProgress.value else 1-lightProgress.value
                project(points[(t*points.lastIndex).roundToInt()])?.let { p ->
                    drawCircle(Color.Cyan.copy(.35f),12*density,p)
                    drawCircle(Color.White,5*density,p)
                }
            }
        }
        val used=mutableListOf<Offset>()
        pins.forEach { a -> project(a.vector)?.let {
            drawCircle(Color(0xff106bba),5*density,it)
            drawCircle(Color.White,3*density,it)
            if(camera.zoom>1.25f && used.none { p -> abs(p.x-it.x)<40*density && abs(p.y-it.y)<16*density }) {
                used.add(it)
                label.textSize=11*density
                label.setShadowLayer(density*3,0f,0f,if(light) -1 else android.graphics.Color.BLACK)
                drawContext.canvas.nativeCanvas.drawText(a.code,it.x+8*density,it.y+4*density,label)
            }
        } }
    }
}
