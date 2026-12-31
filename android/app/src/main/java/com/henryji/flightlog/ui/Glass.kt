package com.henryji.flightlog.ui

import android.graphics.BitmapShader
import android.graphics.Paint
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.unit.dp
import kotlin.math.min

val Solid = compositionLocalOf { false }
val accent @Composable get() = MaterialTheme.colorScheme.primary
// Only register visible floating controls, never children of a dialog.
val GlobeLenses=compositionLocalOf<MutableMap<Any,Rect>?> { null }
val TileBackdrop=compositionLocalOf<Backdrop?> { null }
private val InsidePanel=compositionLocalOf { false }

// Distance and normal of a rounded rectangle. The bevel bends the sharp input more strongly
// toward the perimeter. Two displaced samples separate the red and blue fringes at the rim.
private const val OPTICS="""
uniform shader sharpImage;
uniform shader blurImage;
uniform float2 extent;
uniform float2 origin;
uniform float2 sampling;
uniform float radius;
uniform float scale;
uniform float light;
uniform float motion;
half4 main(float2 p) {
    float2 halfSize=extent*.5;
    float2 v=p-halfSize;
    float2 q=abs(v)-halfSize+radius;
    float2 corner=max(q,float2(0.));
    float distanceIn=radius-length(corner)-min(max(q.x,q.y),0.);
    float2 n=sign(v)*(length(corner)>.001 ? normalize(corner) :
        (q.x>q.y ? float2(1.,0.) : float2(0.,1.)));
    float depth=max(0.,distanceIn/scale);
    float bevel=1.-smoothstep(0.,19.,depth);
    float rim=1.-smoothstep(0.,1.35,depth);
    float glint=pow(max(0.,1.-abs(depth-2.)*.29),3.);
    float2 ray=n*scale*(bevel*(12.+5.*motion)+2.5*bevel*bevel);
    float2 uv=(origin+p-ray-v*.022)*sampling;
    float2 split=n*sampling*scale*.86*bevel;
    half3 base=blurImage.eval(uv).rgb;
    if (bevel>.001) {
        half3 detail=half3(sharpImage.eval(uv+split).r,sharpImage.eval(uv).g,sharpImage.eval(uv-split).b);
        float foot=smoothstep(.83,1.,p.y/extent.y);
        base=mix(base,detail,bevel*(.61-.40*foot));
    }
    float luma=dot(base,half3(.2126,.7152,.0722));
    half3 vivid=clamp(mix(half3(luma),base,1.48),0.,1.);
    half3 tint=mix(half3(.042,.093,.157),half3(.965,.985,1.),light);
    float opacity=mix(.29+.48*luma,.31+.43*(1.-luma),light);
    half3 result=mix(vivid,tint,opacity*(1.-.47*bevel));
    float2 lamp=normalize(float2(-.62+motion*.44,-.86));
    float spec=pow(abs(dot(n,lamp)),4.);
    float glare=.055*pow(1.-p.y/extent.y,3.)+.025*(1.-p.x/extent.x);
    result+=half3(.81,.92,1.)*(glare+bevel*(.025+.095*spec)+glint*(.06+.24*spec));
    result*=1.-.10*smoothstep(0.,3.,depth)*(1.-smoothstep(3.,10.,depth));
    result=mix(result,half3(1.),rim*(.26+.64*spec));
    return half4(result,1.);
}
"""

private interface Lens {
    fun draw(scope:DrawScope,position:Offset,radius:Float)
}

@RequiresApi(33)
private class RefractingLens(val scene:Backdrop,light:Boolean):Lens {
    private val shader=RuntimeShader(OPTICS).apply {
        fun sampler(bitmap:android.graphics.Bitmap)=BitmapShader(bitmap,Shader.TileMode.CLAMP,Shader.TileMode.CLAMP).apply {
            setFilterMode(BitmapShader.FILTER_MODE_LINEAR)
        }
        setInputShader("sharpImage",sampler(scene.near))
        setInputShader("blurImage",sampler(scene.soft))
        setFloatUniform("sampling",scene.soft.width.toFloat()/scene.width,scene.soft.height.toFloat()/scene.height)
        setFloatUniform("light",if(light) 1f else 0f)
    }
    private val paint=Paint(Paint.ANTI_ALIAS_FLAG).apply { shader=this@RefractingLens.shader }
    override fun draw(scope:DrawScope,position:Offset,radius:Float) = with(scope) {
        shader.setFloatUniform("extent",size.width,size.height)
        shader.setFloatUniform("origin",position.x-scene.x,position.y-scene.y)
        shader.setFloatUniform("scale",density)
        shader.setFloatUniform("radius",radius)
        shader.setFloatUniform("motion",(position.y/scene.height).coerceIn(0f,1f))
        drawContext.canvas.nativeCanvas.drawRect(0f,0f,size.width,size.height,paint)
    }
}

private class FrostedLens(val scene:Backdrop,val tint:Color):Lens {
    val image=scene.soft.asImageBitmap()
    override fun draw(scope:DrawScope,position:Offset,radius:Float) = with(scope) {
        drawImage(image,dstOffset=androidx.compose.ui.unit.IntOffset(scene.x-position.x.toInt(),scene.y-position.y.toInt()),
            dstSize=androidx.compose.ui.unit.IntSize(scene.width,scene.height))
        drawRect(tint.copy(alpha=.55f))
    }
}

@Composable
fun Glass(modifier: Modifier=Modifier, round: Int=26, thick: Boolean=false,
          panel:Boolean=false, interactive:Boolean=false,
          page:androidx.compose.ui.graphics.layer.GraphicsLayer?=null, content: @Composable BoxScope.()->Unit) {
    val shape=RoundedCornerShape(round.dp)
    val tint=MaterialTheme.colorScheme.surface
    val bright=tint.luminance()>.5f
    val solid=Solid.current
    val nested=InsidePanel.current
    val scene=when {
        solid || nested -> null
        panel -> Scene.current
        else -> TileBackdrop.current
    }
    val globe=if(!panel && !solid && !nested) GlobeLenses.current else null
    val key=remember { Any() }
    DisposableEffect(globe) { onDispose { globe?.remove(key) } }
    val lens=remember(scene,tint) {
        scene?.let {
            if(Build.VERSION.SDK_INT>=33) runCatching { RefractingLens(it,bright) }.getOrNull()
                ?: FrostedLens(it,tint) else FrostedLens(it,tint)
        }
    }
    val position=remember { mutableStateOf(Offset.Zero) }
    var pressed by remember { mutableStateOf(false) }
    val squeeze by animateFloatAsState(if(pressed) .955f else 1f,spring(.58f,560f),label="Glass press")
    val press=if(interactive && !solid && android.animation.ValueAnimator.areAnimatorsEnabled())
        Modifier.graphicsLayer { scaleX=squeeze; scaleY=squeeze }.pointerInput(Unit) {
            try {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed=false,pass=PointerEventPass.Initial)
                    pressed=true
                    do { val event=awaitPointerEvent(PointerEventPass.Initial) } while(event.changes.any { it.pressed })
                    pressed=false
                }
            } finally { pressed=false }
        } else Modifier
    val track=if(scene!=null || globe!=null || (panel && !solid)) Modifier.onGloballyPositioned {
        if(globe!=null) globe[key]=it.boundsInRoot()
        if(scene!=null || panel) position.value=it.localToScreen(Offset.Zero)
    } else Modifier
    val alpha=when {
        solid -> 1f
        page!=null -> if(bright) .49f else .37f
        panel || thick -> .83f
        nested -> if(bright) .38f else .29f
        globe!=null -> if(bright) .39f else .30f
        bright -> .60f
        else -> .49f
    }
    val edge=Brush.linearGradient(listOf(
        Color.White.copy(if(nested) .45f else .83f),Color.White.copy(.10f),
        Color.White.copy(.035f),Color.White.copy(if(nested) .24f else .55f)))
    val shadow=if(panel) 20 else if(nested) 4 else 10
    Box(modifier.then(press).then(track)
        .shadow(shadow.dp,shape,ambientColor=Color(0x25132d52),spotColor=Color(0x40132d52))
        .clip(shape).border(if(panel) 1.25.dp else .85.dp,edge,shape)) {
        if(page!=null && !solid) PageLens(page,Brush.verticalGradient(listOf(tint,tint)))
        // Only this layer is filtered. All glyphs and controls are drawn afterward.
        Canvas(Modifier.matchParentSize()) {
            if(size.minDimension<=0) return@Canvas
            if(solid) drawRect(tint)
            else {
                if(lens!=null && position.value.isSpecified) {
                    lens.draw(this,position.value,min(round.dp.toPx(),size.minDimension/2))
                } else {
                    drawRect(tint.copy(alpha))
                    val white=if(bright) .34f else if(nested) .095f else .14f
                    drawRect(Brush.linearGradient(listOf(Color.White.copy(white),Color.White.copy(.014f),
                        Color(0xff87cfff).copy(.065f),Color.White.copy(white*.55f))))
                }
                val shine=if(panel) .10f else if(nested) .085f else .18f
                if(interactive) {
                    val glimmer=((1f-squeeze)/.045f).coerceIn(0f,1.2f)
                    drawRect(Brush.radialGradient(listOf(Color.White.copy(.09f+.19f*glimmer),Color.Transparent),
                        center=Offset(size.width*(.18f+.44f*glimmer),0f),radius=size.maxDimension*.72f))
                }
                drawRect(Brush.verticalGradient(listOf(Color.White.copy(shine),Color.Transparent),
                    endY=min(size.height*.4f,16.dp.toPx())))
                drawRect(Brush.verticalGradient(listOf(Color.Transparent,Color(0xff8dcfff).copy(.11f)),
                    startY=(size.height-7.dp.toPx()).coerceAtLeast(0f)))
            }
        }
        if(panel) CompositionLocalProvider(InsidePanel provides true) { content() } else content()
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun Pill(label:String,selected:Boolean=false,hold:(()->Unit)?=null,click:()->Unit) {
    Glass(round=40,interactive=true) {
        Label(label,Modifier.combinedClickable(onLongClick=hold,onClick=click).background(if(selected) accent.copy(.16f) else Color.Transparent)
            .padding(horizontal=16.dp,vertical=12.dp),color=if(selected) accent else LocalContentColor.current,
            style=MaterialTheme.typography.labelLarge)
    }
}

// The lists live in the same Compose tree as the floating tab bar. Replay their recorded
// display list under the pill, so a scrolling row is blurred without taking screenshots.
@Composable
fun Modifier.recordPage(page:androidx.compose.ui.graphics.layer.GraphicsLayer?):Modifier =
    if(page==null) this else this.drawWithContent {
        page.record { this@drawWithContent.drawContent() }
        drawLayer(page)
    }

@Composable
fun BoxScope.PageLens(page:androidx.compose.ui.graphics.layer.GraphicsLayer,background:Brush) {
    val coords=remember { mutableStateOf(Offset.Zero) }
    val density=androidx.compose.ui.platform.LocalDensity.current.density
    var bounds by remember { mutableStateOf(androidx.compose.ui.unit.IntSize.Zero) }
    val effect=remember(density,bounds) {
        if(Build.VERSION.SDK_INT>=31) {
            val blur=android.graphics.RenderEffect.createBlurEffect(11f*density,11f*density,Shader.TileMode.CLAMP)
            if(Build.VERSION.SDK_INT>=33 && bounds.width>0) runCatching {
                val shader=RuntimeShader("""
                    uniform shader inputLayer;
                    uniform float density;
                    uniform float2 bounds;
                    half4 main(float2 p) {
                        float2 v=p-.5*bounds;
                        float reach=max(0.,(bounds.x-bounds.y)*.5);
                        v.x-=clamp(v.x,-reach,reach);
                        float depth=(bounds.y*.5-length(v))/density;
                        return inputLayer.eval(p-v*.27*(1.-smoothstep(0.,14.,depth)));
                    }
                """)
                shader.setFloatUniform("density",density)
                shader.setFloatUniform("bounds",bounds.width.toFloat(),bounds.height.toFloat())
                android.graphics.RenderEffect.createChainEffect(
                    android.graphics.RenderEffect.createRuntimeShaderEffect(shader,"inputLayer"),blur).asComposeRenderEffect()
            }.getOrNull() ?: blur.asComposeRenderEffect() else blur.asComposeRenderEffect()
        } else null
    }
    if(effect!=null) Canvas(Modifier.matchParentSize().onSizeChanged { bounds=it }.onGloballyPositioned {
        coords.value=it.positionInRoot()
    }.graphicsLayer {
        renderEffect=effect
    }) {
        drawRect(background)
        translate(-coords.value.x,-coords.value.y) { drawLayer(page) }
    }
}


@Composable
fun insetColors():TextFieldColors {
    val tint=MaterialTheme.colorScheme.surface
    val solid=Solid.current
    return OutlinedTextFieldDefaults.colors(
        focusedContainerColor=tint.copy(if(solid) 1f else .60f),
        unfocusedContainerColor=tint.copy(if(solid) 1f else .35f),
        unfocusedBorderColor=LocalContentColor.current.copy(if(solid) .68f else .29f),
        focusedBorderColor=accent,
        unfocusedLabelColor=LocalContentColor.current.copy(if(solid) 1f else .84f)
    )
}
