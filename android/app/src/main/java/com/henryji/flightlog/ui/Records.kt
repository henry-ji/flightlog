package com.henryji.flightlog.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.henryji.flightlog.core.*
import com.henryji.flightlog.data.*
import org.json.JSONObject
import java.time.LocalDate

private fun duration(m:Int) = "${m/60} 小时 ${m%60} 分"
private val padding=PaddingValues(start=16.dp,end=16.dp,top=88.dp,bottom=115.dp)

@Composable
fun Ticket(book:Book,f:Flight,open:()->Unit) {
    val ink=runCatching { Color(android.graphics.Color.parseColor(book.color(f.airline))) }.getOrNull() ?: accent
    val stripe=runCatching { Color(android.graphics.Color.parseColor(book.color(f.airline,true))) }.getOrDefault(ink)
    Glass(Modifier.fillMaxWidth()) {
        Box(Modifier.align(Alignment.TopCenter).size(52.dp,3.dp).background(Brush.horizontalGradient(listOf(ink,stripe)),
            androidx.compose.foundation.shape.CircleShape))
        Column(Modifier.fillMaxWidth().background(Brush.linearGradient(listOf(ink.copy(.105f),Color.Transparent,Color.Transparent)))
            .clickable(onClick=open).padding(18.dp),
            verticalArrangement=Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment=Alignment.CenterVertically) {
                CarrierIcon(book,f.airline)
                Spacer(Modifier.width(9.dp))
                Label(f.num+"  "+book.airlines[f.airline]?.str("short").orEmpty(),
                    Modifier.weight(1f),color=accent,fontWeight=FontWeight.Bold)
                Label(f.date,style=MaterialTheme.typography.labelLarge)
            }
            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
                @Composable fun Stop(code:String,time:String,left:Boolean) {
                    Column(horizontalAlignment=if(left) Alignment.Start else Alignment.End) {
                        Label(code,fontSize=29.sp,fontWeight=FontWeight.Bold)
                        Label(book.airports[code]?.city.orEmpty(),style=MaterialTheme.typography.labelMedium)
                        Label(time,fontWeight=FontWeight.SemiBold)
                    }
                }
                Stop(f.dep,f["depTime"],true)
                Column(Modifier.weight(1f),horizontalAlignment=Alignment.CenterHorizontally) {
                    Label("──  ✈  ──",color=accent)
                    if(!f.raw.isNull("arrDelayMin")) {
                        val delay=f.raw.optInt("arrDelayMin")
                        Label(when { delay<0 -> "提前 "+(-delay)+" 分"; delay>15 -> "延误 "+delay+" 分"; else -> "准点" },
                            color=if(delay>15) Color(0xffe26b43) else accent,style=MaterialTheme.typography.labelSmall)
                    }
                    Label(duration(f.minutes),style=MaterialTheme.typography.labelMedium)
                }
                Stop(f.arr,f["arrTime"],false)
            }
            val divider=LocalContentColor.current.copy(.28f)
            Canvas(Modifier.fillMaxWidth().height(1.dp)) {
                drawLine(divider,Offset.Zero,Offset(size.width,0f),density,pathEffect=PathEffect.dashPathEffect(floatArrayOf(4*density,4*density)))
            }
            Label(listOf("${f.km} km",f["aircraft"],f["cabin"].ifBlank { "经济舱" },f["seat"]).filter(String::isNotBlank)
                .joinToString("    ·    "),style=MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
fun Journal(book:Book,open:(Flight)->Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    var year by rememberSaveable { mutableStateOf("") }
    var airline by rememberSaveable { mutableStateOf("") }
    var sort by rememberSaveable { mutableIntStateOf(0) }
    var expanded by rememberSaveable { mutableStateOf(false) }
    val sorts=listOf("最新优先","最早优先","最长优先","最远优先")
    val results=remember(query,book,year,airline,sort) {
        book.flights.filter { f ->
            val search=listOf(f.num,f.date,f.dep,f.arr,book.airports[f.dep]?.name,book.airports[f.arr]?.name,book.airports[f.dep]?.city,book.airports[f.arr]?.city,
                f["aircraft"],f["reg"],f["note"],book.airlines[f.airline]?.str("name")).joinToString(" ")
            f.date.startsWith(year) && (airline.isEmpty() || f.airline==airline) &&
                query.trim().split(" ").all { (search+" "+f["cabin"]+" "+f["seat"]).contains(it,true) }
        }.let { list -> when(sort) {
            1 -> list.reversed()
            2 -> list.sortedByDescending { it.minutes }
            3 -> list.sortedByDescending { it.km }
            else -> list
        } }
    }
    LazyColumn(Modifier.widthIn(max=760.dp).fillMaxSize(),contentPadding=padding,verticalArrangement=Arrangement.spacedBy(14.dp)) {
        item { Glass { TextField(query,{ query=it },Modifier.fillMaxWidth(),singleLine=true,
            placeholder={ Label("搜索航班、机场、日期或机型") },colors=TextFieldDefaults.colors(
                focusedContainerColor=androidx.compose.ui.graphics.Color.Transparent,
                unfocusedContainerColor=androidx.compose.ui.graphics.Color.Transparent)) } }
        item {
            Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                Pill("筛选 · "+results.size+" 段",expanded) { expanded=!expanded }
                Pill(sorts[sort]) { sort=(sort+1)%sorts.size }
                if(year!="" || airline!="") Pill("重置") { year=""; airline="" }
            }
        }
        if(expanded) item {
            Column(verticalArrangement=Arrangement.spacedBy(8.dp)) {
                Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(7.dp)) {
                    for(y in listOf("")+book.flights.map { it.date.take(4) }.distinct()) Pill(y.ifEmpty { "全部年份" },year==y) { year=y }
                }
                Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(7.dp)) {
                    for(code in listOf("")+book.flights.map { it.airline }.distinct()) Pill(code.ifEmpty { "全部航司" },code==airline) { airline=code }
                }
            }
        }
        if(results.isEmpty()) item { Label(if(book.flights.isEmpty()) "点右上角 + 添加航班，或从设置导入 JSON。" else "没有匹配的航班") }
        items(results,key={ it.id }) { f -> Ticket(book,f) { open(f) } }
    }
}

@Composable
fun Summary(book:Book,open:(List<Flight>)->Unit) {
    var year by rememberSaveable { mutableStateOf("") }
    val rows=remember(book,year) { book.flights.filter { it.date.startsWith(year) } }
    LazyColumn(Modifier.widthIn(max=760.dp).fillMaxSize(),contentPadding=padding,verticalArrangement=Arrangement.spacedBy(14.dp)) {
        item { Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            for(y in listOf("")+book.flights.map { it.date.take(4) }.distinct())
                Pill(y.ifEmpty { "全部" },year==y) { year=y }
        } }
        item { Glass(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(22.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                Label("累计飞行距离",color=accent)
                Label("${rows.sumOf { it.km }} km",fontSize=34.sp,fontWeight=FontWeight.Bold)
                Label("${rows.size} 次飞行    ·    ${duration(rows.sumOf { it.minutes })}")
                Label("${rows.flatMap { listOf(it.dep,it.arr) }.distinct().size} 座机场    ·    ${rows.distinctBy { it.route }.size} 条航线")
            }
        } }
        if(rows.isNotEmpty()) item {
            val delays=rows.mapNotNull { if(it.raw.isNull("arrDelayMin")) null else it.raw.optInt("arrDelayMin") }
            val countries=rows.flatMap { listOf(it.dep,it.arr) }.mapNotNull { book.airports[it]?.country }.filter { it.isNotBlank() }.distinct()
            val known=rows.filter { !book.airports[it.dep]?.country.isNullOrBlank() && !book.airports[it.arr]?.country.isNullOrBlank() }
            val domestic=known.count { book.airports[it.dep]?.country==book.airports[it.arr]?.country }
            Glass(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(18.dp),verticalArrangement=Arrangement.spacedBy(9.dp)) {
                    Label("足迹与准点率",fontSize=19.sp,fontWeight=FontWeight.Bold)
                    Label("覆盖 "+countries.size+" 个国家或地区")
                    Label("国内 "+domestic+" 段    国际 "+(known.size-domestic)+" 段    未知 "+(rows.size-known.size)+" 段")
                    if(delays.isNotEmpty()) {
                        val rate=delays.count { it<=15 }.toFloat()/delays.size
                        LinearProgressIndicator(progress={rate},modifier=Modifier.fillMaxWidth())
                        Label("准点 %.1f%%  ·  提前 %d 次  ·  共 %d 段有记录".format(rate*100,delays.count { it<0 },delays.size))
                    }
                    val actual=rows.sumOf { it.raw.optInt("actualDurationMin") }
                    if(actual>0) Label("实际飞行 "+duration(actual))
                    val timed=rows.filter { it.minutes>0 }
                    for((label,f) in listOf("最长" to timed.maxByOrNull { it.minutes },"最短" to timed.minByOrNull { it.minutes },
                        "最大延误" to rows.filter { it.raw.optInt("arrDelayMin")>0 }.maxByOrNull { it.raw.optInt("arrDelayMin") })) {
                        if(f!=null) Pill(label+"  "+f.num+" · "+duration(if(label=="最大延误") f.raw.optInt("arrDelayMin") else f.minutes)) { open(listOf(f)) }
                    }
                }
            }
        }
        val groups=listOf((if(year=="") "年度分布" else "月度分布") to rows.groupBy { if(year=="") it.date.take(4) else it.date.take(7) },
            "制造商" to rows.groupBy { f ->
                val model=f["aircraft"].uppercase()
                when {
                    Regex("AIRBUS|空客|A[23]").containsMatchIn(model) -> "空客"
                    Regex("BOEING|波音|7[0-9]{2}").containsMatchIn(model) -> "波音"
                    Regex("COMAC|商飞|ARJ21|C919|C909").containsMatchIn(model) -> "中国商飞"
                    else -> "其他"
                }
            },"航空公司" to rows.groupBy { it.airline },"航线" to rows.groupBy { it.route },
            "机型" to rows.groupBy { it["aircraft"].ifEmpty { "未知机型" } },
            "机场" to rows.flatMap { listOf(it.dep to it,it.arr to it) }.groupBy({it.first},{it.second}))
        for ((title,entries) in groups) if(entries.isNotEmpty()) {
            item { Label(title,fontSize=20.sp,fontWeight=FontWeight.Bold) }
            val ranked=if(title.endsWith("分布")) entries.toList().sortedBy { it.first } else entries.toList()
                .sortedWith(compareByDescending<Pair<String,List<Flight>>> { it.second.size }
                    .thenByDescending { if(title=="机场") 0 else it.second.sumOf { f -> f.minutes } }.thenBy { it.first })
            val max=ranked.maxOf { it.second.size }
            items(ranked) { (name,list) ->
                Glass(Modifier.fillMaxWidth()) {
                    Column(Modifier.clickable { open(list) }.padding(16.dp)) {
                        Row {
                            if(title=="航空公司") { CarrierIcon(book,name); Spacer(Modifier.width(8.dp)) }
                            Label(when(title) {
                                "机场" -> name+"  "+book.airports[name]?.city.orEmpty()
                                "航空公司" -> book.airlines[name]?.str("name") ?: name
                                else -> name
                            },Modifier.weight(1f)); Label("${list.size} 次") }
                        Spacer(Modifier.height(9.dp))
                        LinearProgressIndicator(progress={list.size.toFloat()/max},modifier=Modifier.fillMaxWidth())
                    }
                }
            }
        }
    }
}

val fields=listOf("num" to "航班号","date" to "日期 YYYY-MM-DD","dep" to "出发机场","arr" to "到达机场",
    "depTime" to "计划起飞 HH:mm","arrTime" to "计划到达 HH:mm","depTimeAct" to "实际起飞 HH:mm",
    "arrTimeAct" to "实际到达 HH:mm","aircraft" to "机型","reg" to "注册号","cabin" to "舱位","seat" to "座位","depTerminal" to "出发航站楼","arrTerminal" to "到达航站楼",
    "operatingAirline" to "实际承运航司","stopover" to "经停机场","bookingClass" to "子舱位代码","price" to "票价","note" to "备注")

@Composable
fun rememberDraft(f:Flight?) = rememberSaveable(f?.id) {
        mutableStateOf(ArrayList(fields.map { (k,_) -> f?.get(k) ?: when(k) {
            "date" -> LocalDate.now().toString()
            "cabin" -> "经济舱"
            else -> ""
        }}))
    }
@Composable
fun Editor(values:MutableState<ArrayList<String>>,book:Book,store:FlightStore) {
    Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(10.dp)) {
        fields.chunked(2).forEachIndexed { idx,pair ->
            if(idx==1) LookupButton(store,values)
            if(idx==3) {
                val preview=remember(values.value,book) {
                    runCatching {
                        val row=JSONObject()
                        fields.forEachIndexed { i,(name,_) -> row.put(name,values.value[i].trim()) }
                        Flight(book.calculate(row))
                    }.getOrNull()
                }
                if(preview!=null) Glass(Modifier.fillMaxWidth()) {
                    Label(preview.dep+"  →  "+preview.arr+"    "+preview.km+" km    ·    "+duration(preview.minutes),
                        Modifier.padding(12.dp),color=accent,style=MaterialTheme.typography.labelLarge)
                }
            }
            Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                pair.forEachIndexed { j,(key,label) ->
                    val pos=idx*2+j
                    val v=values.value[pos]
                    Column(Modifier.weight(1f)) {
                        OutlinedTextField(v,{ input ->
                            values.value=ArrayList(values.value).also {
                                it[pos]=if(key in listOf("num","dep","arr","reg","seat","operatingAirline","bookingClass","stopover")) input.uppercase().replace(" ","") else input
                            }
                        },Modifier.fillMaxWidth(),singleLine=key!="note",colors=insetColors(),
                            keyboardOptions=androidx.compose.foundation.text.KeyboardOptions(
                                capitalization=if(key in listOf("num","dep","arr","reg","seat","bookingClass","operatingAirline"))
                                    androidx.compose.ui.text.input.KeyboardCapitalization.Characters else androidx.compose.ui.text.input.KeyboardCapitalization.None,
                                keyboardType=if(key=="price") androidx.compose.ui.text.input.KeyboardType.Decimal else androidx.compose.ui.text.input.KeyboardType.Text),
                            label={ Label(label,fontSize=12.sp) },
                            shape=androidx.compose.foundation.shape.RoundedCornerShape(18.dp))
                        if(key=="dep" || key=="arr") {
                            book.airports[v]?.let { Label(it.city,color=accent) }
                            if(v.isNotEmpty() && v !in book.airports) {
                                book.airports.values.filter { it.code.startsWith(v) || it.city.contains(v) }.take(3).forEach { a ->
                                    Label(a.code+" "+a.city,Modifier.clickable {
                                        values.value=ArrayList(values.value).also { it[pos]=a.code }
                                    }.padding(6.dp))
                                }
                            }
                        }
                    }
                }
            }
        }

    }
}

@Composable
fun Settings(store:FlightStore,navigate:(String)->Unit) {
    val english=English.current
    val theme by store.appearance.collectAsStateWithLifecycle()
    val solid by store.solid.collectAsStateWithLifecycle()
    val connected by store.connected.collectAsStateWithLifecycle()
    Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement=Arrangement.spacedBy(6.dp)) {
            for(name in listOf("跟随系统","浅色","深色")) Pill(name,theme==name) { store.theme(name) }
        }
        Row(verticalAlignment=Alignment.CenterVertically) {
            Label("降低透明度",Modifier.weight(1f))
            Switch(solid,{store.toggle()})
        }
        Row(verticalAlignment=Alignment.CenterVertically) {
            Label("语言",Modifier.weight(1f))
            Pill("简体中文",!english) { store.language(false) }
            Pill("English",english) { store.language(true) }
        }
        for(group in listOf(listOf("航司与配色","机场库"),listOf("航班查询","GitHub 同步"),listOf("导入、导出与备份"))) {
            Glass(Modifier.fillMaxWidth()) {
                Column {
                    group.forEachIndexed { i,title ->
                        if(i>0) HorizontalDivider(color=accent.copy(.14f))
                        Row(Modifier.fillMaxWidth().clickable { navigate(title) }.padding(17.dp)) {
                            Label(title,Modifier.weight(1f))
                            if(title=="GitHub 同步") Label(if(connected.isBlank()) "未连接  " else "已启用  ",color=accent)
                            Label("›",color=accent,fontSize=22.sp)
                        }
                    }
                }
            }
        }
        Label("航迹 · Android 3.0.1    记录默认保存在本机",style=MaterialTheme.typography.bodySmall)
    }
}
@Composable
fun DataSettings(store:FlightStore) {
    var clearing by remember { mutableStateOf(false) }
    val xlsx=rememberLauncherForActivityResult(CreateDocument("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")) { it?.let(store::excel) }
    val history by store.backups.collectAsStateWithLifecycle()
    val task=rememberTask(store)
    var pending by remember { mutableStateOf<FlightStore.Preview?>(null) }
    val read=rememberLauncherForActivityResult(OpenDocument()) { uri ->
        if(uri!=null) task.run({store.preview(uri,null)}) { pending=it }
    }
    val write=rememberLauncherForActivityResult(CreateDocument("application/json")) { it?.let(store::export) }
    Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(12.dp)) {
        if(clearing) {
            Label("清空本机所有记录和自定义资料？启用同步后，删除也会同步至其他设备。")
            Pill("取消") { clearing=false }
            Pill("确认清空") { store.clearAll(); clearing=false }
        } else if(task.working) LinearProgressIndicator() else if(pending!=null) {
            Label(pending!!.original.flights.size.toString()+"  →  "+pending!!.count+" "+tr("航段"),fontWeight=FontWeight.Bold)
            Label("将替换本机所有航班，原记录会自动备份。已启用同步时，替换也会同步到其他设备。")
            Row(horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                Pill("取消") { pending=null }
                Pill("确认替换",true) {
                    pending?.let { store.applyPreview(it) { pending=null } }
                }
            }
        } else {
            Pill("导入 JSON") { read.launch(arrayOf("application/json","text/plain","application/octet-stream")) }
            Pill("导出 JSON") { write.launch("FlightLog-${LocalDate.now()}.json") }
            Pill("导出 Excel 行程") { xlsx.launch("FlightLog-"+LocalDate.now()+".xlsx") }
            Pill("清空航班和自定义资料") { clearing=true }
            Label("本机备份  ·  ${history.size} / 40",fontWeight=FontWeight.Bold)
            history.forEach { file -> Pill("恢复  "+file.nameWithoutExtension) { task.run({store.preview(null,file)}) { pending=it } } }
        }
    }
}

@Composable fun FlightDetails(book:Book,f:Flight) {
    val a=book.airports[f.dep]
    val b=book.airports[f.arr]
    val day=runCatching {
        val date=LocalDate.parse(f.date)
        val start=date.atTime(java.time.LocalTime.parse(f["depTime"])).atZone(a!!.zone)
        val end=date.atTime(java.time.LocalTime.parse(f["arrTime"])).atZone(b!!.zone)
        (-1L..2L).first { end.plusDays(it).isAfter(start) }
    }.getOrDefault(0L)
    Glass(Modifier.fillMaxWidth()) {
        Column(Modifier.fillMaxWidth().padding(16.dp),verticalArrangement=Arrangement.spacedBy(10.dp)) {
            Label("当地时刻",fontWeight=FontWeight.Bold)
            for((side,airport) in listOf("dep" to a,"arr" to b)) {
                val arrival=side=="arr"
                val suffix=if(!arrival || day==0L) "" else if(day>0) " +$day 天" else " $day 天"
                Label((airport?.name ?: f[side])+"  "+f[side+"Terminal"],color=accent)
                Label("计划 "+f[side+"Time"].ifBlank { "—" }+suffix+"    实际 "+f[side+"TimeAct"].ifBlank { "—" })
                val delay=side+"DelayMin"
                if(!f.raw.isNull(delay)) Label("偏差 %+d 分钟".format(f.raw.optInt(delay)),style=MaterialTheme.typography.bodySmall)
            }
            if(!f.raw.isNull("actualDurationMin")) Label("实际时长 "+duration(f.raw.optInt("actualDurationMin")))
        }
    }
    val info=fields.drop(8).filter { (key,_) -> key !in listOf("depTerminal","arrTerminal","note") && f[key].isNotBlank() }
    if(info.isNotEmpty()) Glass(Modifier.fillMaxWidth()) {
        Column(Modifier.fillMaxWidth().padding(16.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
            for((key,label) in info) Row {
                Label(label,Modifier.weight(1f))
                Text(f[key],fontWeight=FontWeight.SemiBold)
            }
        }
    }
    if(f["note"].isNotBlank()) Glass(Modifier.fillMaxWidth()) {
        androidx.compose.foundation.text.selection.SelectionContainer { Text(f["note"],Modifier.padding(16.dp)) }
    }
}
