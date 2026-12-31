package com.henryji.flightlog.ui

import androidx.activity.compose.*
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.activity.result.contract.ActivityResultContracts.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.henryji.flightlog.core.*
import com.henryji.flightlog.data.*
import com.henryji.flightlog.globe.*
import org.json.JSONObject
import java.time.LocalDate
import kotlin.math.*

@Composable
private fun Tool(icon:ImageVector,label:String,action:()->Unit) {
    Glass(round=40,interactive=true) { IconButton(onClick=action) { Icon(icon,tr(label),tint=accent) } }
}

@Composable
private fun NavIcon(index:Int,label:String,active:Boolean,onClick:()->Unit) {
    val spine=MaterialTheme.colorScheme.surface
    val ink=if(active) accent else LocalContentColor.current
    Column(Modifier.clip(CircleShape).clickable(onClick=onClick)
        .background(if(active) accent.copy(.14f) else Color.Transparent)
        .padding(horizontal=18.dp,vertical=6.dp),horizontalAlignment=Alignment.CenterHorizontally) {
        Canvas(Modifier.size(23.dp)) {
            val w=size.width
            when(index) {
                0 -> {
                    drawCircle(ink,style=androidx.compose.ui.graphics.drawscope.Stroke(2.dp.toPx()))
                    drawOval(ink,androidx.compose.ui.geometry.Offset(w*.27f,0f),
                        androidx.compose.ui.geometry.Size(w*.46f,w),style=androidx.compose.ui.graphics.drawscope.Stroke(1.6.dp.toPx()))
                    drawLine(ink,center.copy(x=0f),center.copy(x=w),1.6.dp.toPx())
                }
                1 -> {
                    drawRoundRect(ink,cornerRadius=androidx.compose.ui.geometry.CornerRadius(w*.17f))
                    drawLine(spine,center.copy(x=w*.22f,y=w*.1f),center.copy(x=w*.22f,y=w*.9f),1.5.dp.toPx())
                }
                else -> listOf(.38f,.68f,1f).forEachIndexed { i,h ->
                    drawRoundRect(ink,androidx.compose.ui.geometry.Offset(i*w*.36f,w*(1-h)),
                        androidx.compose.ui.geometry.Size(w*.26f,w*h),androidx.compose.ui.geometry.CornerRadius(w*.07f))
                }
            }
        }
        Label(label,color=ink,fontSize=11.sp,lineHeight=15.sp,fontWeight=FontWeight.SemiBold)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FlightHome(store:FlightStore,dark:Boolean) {
    val state by store.book.collectAsStateWithLifecycle()
    val error by store.error.collectAsStateWithLifecycle()
    val busy by store.busy.collectAsStateWithLifecycle()
    val tabs=listOf("地图","日志","总结")
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var sheet by rememberSaveable { mutableStateOf("") }
    var selected by rememberSaveable { mutableStateOf("") }
    var group by remember { mutableStateOf<List<Flight>>(emptyList()) }
    var mode by rememberSaveable { mutableIntStateOf(store.services.getInt("map",0)) }
    var expanded by rememberSaveable { mutableStateOf(false) }
    var highlighted by remember { mutableStateOf("") }
    var undo by remember { mutableStateOf<Flight?>(null) }
    LaunchedEffect(undo) { if(undo!=null) { kotlinx.coroutines.delay(5500); undo=null } }
    LaunchedEffect(tab,sheet) { expanded=false }
    val lenses=remember { mutableStateMapOf<Any,Rect>() }
    var moving by remember(tab,mode) { mutableStateOf(false) }
    var camera by rememberSaveable(stateSaver=androidx.compose.runtime.saveable.listSaver(
        save={listOf(it.lat,it.lon,it.zoom.toDouble())},restore={Camera(it[0],it[1],it[2].toFloat())}
    )) { mutableStateOf(Camera()) }
    var hidden by remember { mutableStateOf(setOf<String>()) }
    fun detail(f:Flight) { selected=f.id; sheet="航班详情" }
    fun show(rows:List<Flight>) {
        if(rows.size==1) detail(rows.first()) else { group=rows; sheet="关联航班" }
    }
    val book=state
    val background=if (dark) listOf(Color(0xff163852),Color(0xff060f21),Color(0xff143047))
        else listOf(Color(0xffc9e8ff),Color(0xffedf6ff),Color(0xffc9e9ea))
    Box(Modifier.fillMaxSize().background(Brush.linearGradient(background))) {
        if(book!=null) {
            val all=book.flights
            val visible=remember(all,hidden) { all.filterNot { it.airline in hidden } }
            val current=all.find { it.id==selected }
            BackHandler(tab!=0 && sheet.isEmpty()) { tab=0 }
            if(tab==0) key(mode) {
                if(mode==0) Earth(book,visible,!dark,camera,if(Solid.current) emptyList() else lenses.values.filterNot { it.isEmpty }.take(12),{ camera=it },::show,highlighted)
                else OnlineMap(mode,book,visible,camera,{moving=it},{camera=it},::show)
            }
            val page=if(tab!=0 && !Solid.current && android.os.Build.VERSION.SDK_INT>=31) rememberGraphicsLayer() else null
            if(tab!=0) Box(Modifier.fillMaxSize().recordPage(page).background(Brush.linearGradient(background))
                .safeDrawingPadding(),contentAlignment=Alignment.TopCenter) {
                if(tab==1) Journal(book,::detail) else Summary(book,::show)
            }
            Box(Modifier.align(Alignment.Center).widthIn(max=780.dp).fillMaxSize().safeDrawingPadding(),contentAlignment=Alignment.TopCenter) {
                val tile=rememberBackdrop(tab==0 && mode!=0 && !moving,true,listOf(camera,mode,hidden,book),overlay=false)
                CompositionLocalProvider(GlobeLenses provides (if(tab==0 && mode==0) lenses else null),TileBackdrop provides tile) {
                Row(Modifier.fillMaxWidth().then(if(tab==0) Modifier else Modifier
                    .background(Brush.verticalGradient(listOf(background.first(),background.first(),Color.Transparent))))
                    .padding(16.dp),verticalAlignment=Alignment.CenterVertically,
                    horizontalArrangement=Arrangement.spacedBy(10.dp)) {
                    if(tab==0) Glass(Modifier.weight(1f)) {
                        Row(Modifier.padding(horizontal=8.dp,vertical=7.dp),verticalAlignment=Alignment.CenterVertically) {
                            val metrics=listOf(all.size.toString() to "航段", "%,d".format(all.sumOf {it.km}) to "距离 km",
                                "%.1f".format(all.sumOf {it.minutes}/60.0) to "时长 h")
                            metrics.forEachIndexed { i,(value,label) ->
                                if(i>0) VerticalDivider(Modifier.height(20.dp))
                                Column(Modifier.weight(if(i==1) 1.45f else 1f),horizontalAlignment=Alignment.CenterHorizontally) {
                                    Label(value,fontWeight=FontWeight.Bold,fontSize=14.sp,maxLines=1)
                                    Label(label,fontSize=10.sp,lineHeight=13.sp)
                                }
                            }
                        }
                    } else Label(tabs[tab],Modifier.weight(1f),fontSize=32.sp,fontWeight=FontWeight.Bold)
                    Glass(round=40,interactive=true) {
                        IconButton(onClick={ selected=""; sheet="新增航班" },modifier=Modifier.background(
                            Brush.linearGradient(listOf(Color(0xffb6f4ff),Color(0xff55caff))))) {
                            Icon(Icons.Default.Add,tr("新增航班"),tint=Color(0xff07324a))
                        }
                    }
                    Tool(Icons.Default.Settings,"设置") { sheet="设置" }
                }
                Column(Modifier.align(Alignment.BottomCenter).padding(bottom=12.dp),
                    horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(14.dp)) {
                    undo?.let { f ->
                        Pill("已删除 "+f.num+"  ·  撤销",true) { store.undo(f); undo=null }
                    }
                    if(tab==0) {
                        val codes=all.map { it.airline }.distinct()
                        if(all.isEmpty()) Pill("记录第一段航程") { selected=""; sheet="新增航班" }
                        if(mode!=0) Glass { Label(credit(mode),Modifier.padding(6.dp),fontSize=10.sp) }
                        AnimatedVisibility(expanded && codes.isNotEmpty(),enter=fadeIn()+expandVertically(),exit=fadeOut()+shrinkVertically()) {
                            LazyRow(Modifier.fillMaxWidth().padding(horizontal=16.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                                item { Pill("全部",hidden.isEmpty()) { hidden=emptySet() } }
                                items(codes) { code ->
                                    Pill(book.airlines[code]?.str("short").orEmpty().ifBlank { code },code !in hidden,
                                        hold={ hidden=codes.toSet()-code }) {
                                        hidden=if(code in hidden) hidden-code else hidden+code
                                    }
                                }
                            }
                        }
                        Row(Modifier.fillMaxWidth().padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically) {
                            Pill("底图",hold={ camera=Camera(); hidden=emptySet() }) { sheet="底图" }
                            Spacer(Modifier.weight(1f))
                            if(codes.isNotEmpty()) Pill("航司  "+(if(hidden.isEmpty()) "" else codes.count { it !in hidden }.toString()+"/"+codes.size+" ")+if(expanded) "⌄" else "⌃",expanded) { expanded=!expanded }
                        }
                    }
                    Glass(round=50,thick=tab!=0,page=page) {
                        Row(Modifier.padding(5.dp),horizontalArrangement=Arrangement.spacedBy(5.dp)) {
                            tabs.forEachIndexed { i,label -> NavIcon(i,label,i==tab) { tab=i } }
                        }
                    }
                }
            }
            }
            val backdrop=rememberBackdrop(sheet.isNotEmpty(),tab==0,listOf(tab,mode,dark,book,hidden,camera))
            if(sheet.isNotEmpty()) {
                val sub=sheet in listOf("航司与配色","机场库","航班查询","GitHub 同步","导入、导出与备份")
                val drawer=tab==0 && sheet in listOf("关联航班","航班详情")
                val editing=sheet=="新增航班" || sheet=="编辑航班"
                val initial:String?=if(editing) rememberSaveable(selected) { current?.raw?.toString().orEmpty() }.ifEmpty { null } else null
                val original=remember(initial) { initial?.let { Flight(JSONObject(it)) } }
                val draft=if(editing && (selected.isEmpty() || original!=null)) rememberDraft(original) else null
                val baseline=if(draft!=null) rememberSaveable(selected) { ArrayList(draft.value) } else null
                val dirty=draft!=null && draft.value!=baseline
                var discard by remember { mutableStateOf(false) }
                fun dismiss() { if(dirty) discard=true else sheet="" }
                val blockDismiss by rememberUpdatedState(dirty)
                val modal=rememberModalBottomSheetState(skipPartiallyExpanded=!drawer,confirmValueChange={ value ->
                    if(value==SheetValue.Hidden && blockDismiss) { discard=true; false } else true
                })
                if(discard) androidx.compose.ui.window.Dialog(onDismissRequest={discard=false}) {
                    Glass(thick=true) {
                        Column(Modifier.padding(20.dp),verticalArrangement=Arrangement.spacedBy(12.dp)) {
                            Label("放弃尚未保存的修改？")
                            Pill("继续填写",true) { discard=false }
                            Pill("放弃修改") { discard=false; sheet="" }
                        }
                    }
                }
                CompositionLocalProvider(Scene provides backdrop) {
                ModalBottomSheet(onDismissRequest={dismiss()},sheetState=modal,containerColor=Color.Transparent,
                    shape=RectangleShape, tonalElevation=0.dp,
                    scrimColor=Color.Black.copy(if(drawer) .04f else .14f),
                    dragHandle=null,contentColor=MaterialTheme.colorScheme.onSurface) {
                    Glass(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal=7.dp,vertical=5.dp),36,thick=true,panel=true) {
                        Column(Modifier.padding(start=16.dp,end=16.dp,top=9.dp,bottom=18.dp).imePadding(),verticalArrangement=Arrangement.spacedBy(10.dp)) {
                            Box(Modifier.align(Alignment.CenterHorizontally).size(40.dp,5.dp).background(LocalContentColor.current.copy(.25f),CircleShape))
                            Row(verticalAlignment=Alignment.CenterVertically) {
                                if(sub) Tool(Icons.AutoMirrored.Filled.ArrowBack,"返回设置") { sheet="设置" }
                                Label(sheet,Modifier.weight(1f),fontSize=24.sp,fontWeight=FontWeight.Bold)
                                if(draft!=null) {
                                    Pill("保存",true) {
                                        val row=initial?.let { JSONObject(it) } ?: JSONObject()
                                        fields.forEachIndexed { i,(key,_) -> row.put(key,draft.value[i].trim()) }
                                        store.save(row) { sheet="" }
                                    }
                                    Spacer(Modifier.width(8.dp))
                                }
                                Tool(Icons.Default.Close,"关闭") { dismiss() }
                            }
                            when(sheet) {
                                "设置" -> Settings(store) { sheet=it }
                                "导入、导出与备份" -> DataSettings(store)
                                "航班查询","GitHub 同步" -> ServiceSettings(store,sheet=="GitHub 同步")
                                "航司与配色","机场库" -> CatalogScreen(store,book,sheet=="机场库") { sheet="设置" }
                                "底图" -> {
                                    themes.forEachIndexed { i,title ->
                                        Pill(title,i==mode) { mode=i; store.services.edit().putInt("map",i).apply(); sheet="" }
                                    }
                                    Pill("重置视角和筛选") { camera=Camera(); hidden=emptySet(); sheet="" }
                                    Label("在线底图由 Esri 提供。切换后会向地图服务请求当前区域的瓦片。",style=MaterialTheme.typography.bodySmall)
                                }
                                "关联航班" -> LazyColumn(verticalArrangement=Arrangement.spacedBy(12.dp)) {
                                    items(group) { Ticket(book,it) { detail(it) } }
                                }
                                "新增航班","编辑航班" -> if(draft!=null) Editor(draft,book,store) else Label("此航段已经被删除")
                                "删除航班" -> {
                                    Label("确定删除 ${current?.num} 的记录？")
                                    Pill("确认删除") { store.delete(selected) { undo=current; sheet="" } }
                                }
                                "航班详情" -> if(current!=null) {
                                    Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(14.dp)) {
                                        Ticket(book,current) { sheet="编辑航班" }
                                        FlightDetails(book,current)
                                        Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                                            Pill("编辑") { sheet="编辑航班" }
                                            Pill("删除") { sheet="删除航班" }
                                            val a=book.airports[current.dep]
                                            val b=book.airports[current.arr]
                                            if(a!=null && b!=null) Pill("定位航线",true) {
                                                val mid=a.vector.arc(b.vector)[64]
                                                camera=Camera(Math.toDegrees(asin(mid.z.coerceIn(-1.0,1.0))),
                                                    Math.toDegrees(atan2(mid.y,mid.x)),(8600f/current.km.coerceAtLeast(1)).coerceIn(1f,12f))
                                                highlighted=current.id; hidden=hidden-current.airline; tab=0; sheet=""
                                            }
                                        }
                                    }
                                }
                            }
                            if(busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                        }
                    }
                }
            }
            }
        } else if(busy) CircularProgressIndicator(Modifier.align(Alignment.Center))
        else Column(Modifier.align(Alignment.Center).safeDrawingPadding().padding(20.dp)) {
            Label("无法载入本地记录，原文件已保留")
            val backups by store.backups.collectAsStateWithLifecycle()
            var candidate by remember { mutableStateOf<java.io.File?>(null) }
            if (candidate==null) LazyColumn {
                items(backups) { file -> Pill("选择备份 "+file.nameWithoutExtension) { candidate=file } }
            } else {
                Pill("确认用备份恢复") { candidate?.let(store::restore); candidate=null }
                Pill("取消") { candidate=null }
            }
        }
        error?.let {
            androidx.compose.ui.window.Dialog(onDismissRequest={store.error.value=null}) {
                Glass(thick=true) { Column(Modifier.padding(20.dp),verticalArrangement=Arrangement.spacedBy(12.dp)) {
                    Label(it); Pill("好") { store.error.value=null }
                } }
            }
        }
    }
}
