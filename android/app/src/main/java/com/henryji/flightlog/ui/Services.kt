package com.henryji.flightlog.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.*
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.henryji.flightlog.core.*
import com.henryji.flightlog.data.*
import kotlinx.coroutines.*
import org.json.JSONObject

class Task(private val scope:CoroutineScope,private val store:FlightStore) {
    var working by mutableStateOf(false)
    fun <T> run(work:()->T,done:(T)->Unit) {
        if(working) return
        working=true
        scope.launch {
            try { done(withContext(Dispatchers.IO) { work() }) }
            catch(e:CancellationException) { throw e }
            catch(e:Exception) { store.error.value=e.message ?: "请求失败" }
            finally { working=false }
        }
    }
}
@Composable fun rememberTask(store:FlightStore):Task {
    val scope=rememberCoroutineScope()
    return remember { Task(scope,store) }
}
@Composable fun Entry(label:String,value:String,secret:Boolean=false,onChange:(String)->Unit) {
    OutlinedTextField(value,onChange,Modifier.fillMaxWidth(),singleLine=true,colors=insetColors(),label={Label(label)},
        shape=RoundedCornerShape(18.dp),visualTransformation=if(secret) PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions=androidx.compose.foundation.text.KeyboardOptions(keyboardType=if(secret) KeyboardType.Password else KeyboardType.Text))
}

@Composable fun ServiceSettings(store:FlightStore,cloud:Boolean) {
    val task=rememberTask(store)
    val connected by store.connected.collectAsStateWithLifecycle()
    val status by store.syncStatus.collectAsStateWithLifecycle()
    var repo by remember { mutableStateOf(connected) }
    var token by remember { mutableStateOf("") }
    var vf by remember { mutableStateOf("") }
    var adb by remember { mutableStateOf("") }
    var verified by remember { mutableStateOf<Pair<String,Boolean>?>(null) }
    var message by remember { mutableStateOf("") }
    LaunchedEffect(cloud) {
        task.run({ if(cloud) listOf(store.vault.read("token")) else listOf(store.vault.read("vf"),store.vault.read("adb")) }) {
            if(cloud) token=it.first() else { vf=it.first(); adb=it.last() }
        }
    }
    Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(12.dp)) {
        if(task.working) LinearProgressIndicator(Modifier.fillMaxWidth())
        if(message.isNotEmpty()) Label(message,color=accent)
        if(cloud) {
            if(connected.isNotEmpty()) {
                Label(connected,style=MaterialTheme.typography.titleMedium)
                Label(status.ifEmpty { "前台自动同步已开启" })
                Pill("立即同步",true) { store.sync() }
                Pill("断开连接并清除本机令牌") { store.disconnect(); token=""; verified=null }
            } else {
                Label("仅支持私有仓库。令牌需具备内容读写权限，留空仓库名将使用本人账户下的 flightlog-data。")
                Entry("用户名/仓库名",repo) { repo=it.trim(); verified=null }
                Entry("GitHub 访问令牌",token,true) { token=it.trim(); verified=null }
                fun connect(create:Boolean) {
                    val path=repo
                    val secret=token
                    task.run({ GitHub(secret).connect(path,create) }) {
                        if(path==repo && secret==token) { repo=it.first; verified=it }
                    }
                }
                Pill("连接并检查仓库") { connect(false) }
                verified?.let { (path,exists) ->
                    if(!exists) Pill("确认创建私有仓库 $path") { connect(true) }
                    else {
                        Label("将向 $path 同步本机航班、自定义资料、颜色和删除记录。")
                        Pill("确认启用同步",true) { store.connect(path,token) }
                    }
                }
            }
            Label("更改后延迟 2.5 秒同步。同步失败时保留本机数据，在前台自动重试。")
        } else {
            Label("优先使用飞常准。未配置或额度不足时，近一年的航班使用 AeroDataBox。测试也可能占用额度。")
            for(provider in listOf("vf","adb")) {
                val isVF=provider=="vf"
                val key=if(isVF) vf else adb
                val label=if(isVF) "飞常准" else "AeroDataBox · RapidAPI"
                Entry(label,key,true) { if(isVF) vf=it.trim() else adb=it.trim() }
                Row(verticalAlignment=Alignment.CenterVertically) {
                    Pill("测试连接") { task.run({ store.lookup.probe(provider,key) }) { message=label+" 连接成功" } }
                    Spacer(Modifier.width(10.dp))
                    Label("本月 "+store.lookup.count(provider)+" 次"+if(isVF) "" else store.lookup.remaining()?.let { " · 剩余 $it" }.orEmpty())
                }
            }
            Pill("保存密钥",true) {
                val keys=arrayOf("vf" to vf,"adb" to adb)
                task.run({ store.vault.save(*keys) }) { message="已保存到本机" }
            }
            Label("密钥由 Android Keystore 加密保护。清空输入并保存可移除密钥。")
        }
    }
}

@Composable fun LookupButton(store:FlightStore,values:MutableState<ArrayList<String>>) {
    val task=rememberTask(store)
    var source by remember { mutableStateOf("") }
    Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)) {
        Pill(if(task.working) "查询中…" else "查询航班",true) {
            val old=values.value
            task.run({ store.lookup.flight(old[0],old[1],store.vault.read("vf"),store.vault.read("adb")) }) { row ->
                if(values.value==old) {
                    values.value=ArrayList(old).also { next ->
                        fields.forEachIndexed { i,(key,_) -> if(row.str(key).isNotBlank()) next[i]=row.str(key) }
                    }
                    source=row.str("source")+" "+row.str("status")+if(row.optBoolean("cached")) " · 缓存" else ""
                } else source="草稿已修改，请重新查询"
            }
        }
        Label(source,style=MaterialTheme.typography.bodySmall)
    }
}

@Composable fun CarrierIcon(book:Book,code:String) {
    val data=book.airlines[code]?.str("logo")
    val image=remember(data) {
        if(data!=null && data.length<350000 && data.startsWith("data:image/png;base64,")) runCatching {
            val bytes=java.util.Base64.getDecoder().decode(data.substringAfter(','))
            val bounds=android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds=true }
            android.graphics.BitmapFactory.decodeByteArray(bytes,0,bytes.size,bounds)
            require(bounds.outWidth in 1..1024 && bounds.outHeight in 1..1024)
            android.graphics.BitmapFactory.decodeByteArray(bytes,0,bytes.size).asImageBitmap()
        }.getOrNull() else null
    }
    if(image!=null) Image(image,code,Modifier.size(26.dp))
    else {
        val c=runCatching { Color(android.graphics.Color.parseColor(book.color(code))) }.getOrNull() ?: accent
        Box(Modifier.size(28.dp).background(c,RoundedCornerShape(9.dp)),contentAlignment=Alignment.Center) {
            Label(code,fontSize=11.sp,color=if(c.luminance()>.42f) Color.Black else Color.White)
        }
    }
}

@Composable fun CatalogScreen(store:FlightStore,book:Book,airport:Boolean,close:()->Unit) {
    val task=rememberTask(store)
    var query by remember { mutableStateOf("") }
    var id by remember { mutableStateOf<String?>(null) }
    val draft=remember { mutableStateMapOf<String,String>() }
    val keys=if(airport) listOf("code","name","city","country","lat","lon","tz") else listOf("code","name","short","color","color2")
    val labels=if(airport) listOf("机场代码","机场名称","城市","国家或地区","纬度","经度","时区名或 UTC 时差") else listOf("航司二字码","航司名称","简称","主色 #RRGGBB","副色 #RRGGBB（选填）")
    fun edit(code:String) {
        id=code
        draft.clear()
        val obj=if(airport) book.json.obj("customAirports").optJSONObject(code) else book.airlines[code]
        if(obj!=null) for(k in keys+"logo") draft[k]=obj.str(k)
        draft["code"]=code
        if(airport && obj==null) book.airports[code]?.let {
            draft.putAll(mapOf("name" to it.name,"city" to it.city,"country" to it.country,
                "lat" to it.lat.toString(),"lon" to it.lon.toString(),"tz" to it.zone.id))
        }
        if(!airport) {
            draft["color"]=book.color(code).ifEmpty { "#28A9F5" }
            draft["color2"]=book.color(code,true)
        }
    }
    if(id==null) {
        Column(verticalArrangement=Arrangement.spacedBy(10.dp)) {
            Entry("搜索代码或名称",query) { query=it }
            Pill(if(airport) "添加机场" else "添加航司",true) { edit("") }
            val codes=if(airport) book.airports.keys else book.airlines.keys+book.flights.map { it.airline }
            LazyColumn(verticalArrangement=Arrangement.spacedBy(8.dp)) {
                items(codes.sorted().filter { code ->
                    val text=if(airport) book.airports[code]?.let { it.name+it.city+it.country } else book.airlines[code]?.let { it.str("name")+it.str("short") }
                    (code+text).contains(query,true)
                }) { code ->
                    Glass(Modifier.fillMaxWidth()) {
                        Row(Modifier.fillMaxWidth().clickable { edit(code) }.padding(14.dp),horizontalArrangement=Arrangement.spacedBy(10.dp)) {
                            if(!airport) CarrierIcon(book,code)
                            Label(code,color=accent)
                            Label(if(airport) book.airports[code]!!.name else book.airlines[code]?.str("name").orEmpty())
                        }
                    }
                }
            }
        }
    } else Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(10.dp)) {
        val code=draft["code"].orEmpty()
        Row(horizontalArrangement=Arrangement.spacedBy(10.dp)) {
            Pill("返回列表") { id=null }
            Pill("保存",true) {
                val obj=JSONObject(draft.toMap())
                if(airport) {
                    val lat=draft["lat"]?.toDoubleOrNull()
                    val lon=draft["lon"]?.toDoubleOrNull()
                    if(lat==null || lon==null || !lat.isFinite() || !lon.isFinite()) { store.error.value="请检查经纬度"; return@Pill }
                    obj.put("lat",lat).put("lon",lon)
                    draft["tz"]?.toDoubleOrNull()?.takeIf { it.isFinite() }?.let { obj.put("tz",it) }
                    for(k in listOf("city","country")) obj.put(k,draft[k].orEmpty())
                } else obj.put("short",draft["short"].orEmpty().ifBlank { code })
                store.catalog(airport,code,obj,close)
            }
        }
        keys.forEachIndexed { i,k ->
            if(k=="code" && id!="") Label(code,color=accent) else Entry(labels[i],draft[k].orEmpty()) { draft[k]=if(k=="code") it.uppercase().trim() else it }
            if(k=="code") Pill(if(airport) "飞常准查询机场" else "获取航司图标") {
                if(airport) task.run({store.lookup.airport(code,store.vault.read("vf"))}) { result ->
                    if(code==draft["code"]) keys.forEach { draft[it]=result.str(it) }
                } else task.run({store.lookup.logo(code)}) { if(code==draft["code"]) draft["logo"]=it }
            }
        }
        if(task.working) LinearProgressIndicator()
        if(!airport) {
            Row(horizontalArrangement=Arrangement.spacedBy(10.dp)) {
                for(hex in listOf("#24A5FF","#FF536D","#FFAA34","#19BA8C","#9874FF","#162B53"))
                    Box(Modifier.size(34.dp).background(Color(android.graphics.Color.parseColor(hex)),RoundedCornerShape(17.dp))
                        .clickable { draft["color"]=hex })
            }
            if(!draft["logo"].isNullOrEmpty()) Pill("移除已加载的图标") { draft.remove("logo") }
        }
        if(book.json.obj(if(airport) "customAirports" else "customAirlines").has(code)) {
            var confirm by remember(id) { mutableStateOf(false) }
            Pill(if(confirm) "确认移除自定义资料" else "删除或恢复默认") {
                if(confirm) store.catalog(airport,code,null,close) else confirm=true
            }
        }
    }
}
