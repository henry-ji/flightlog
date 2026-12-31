package com.henryji.flightlog.ui

import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.TextUnit
import org.json.JSONObject

val English=compositionLocalOf { false }
val Labels=staticCompositionLocalOf { JSONObject() }

private val phrases=listOf(
    " 小时 " to "h ", " 分钟" to " min"," 分" to "m"," 次飞行" to " flights"," 座机场" to " airports",
    " 条航线" to " routes","覆盖 " to "Across "," 个国家或地区" to " countries or regions",
    "国内 " to "Domestic "," 段    国际 " to "    International "," 段    未知 " to "    Unknown ",
    " 段" to " flights"," 次" to " times","筛选 · " to "Filter · ","航司  " to "Airlines  ",
    "本月 " to "This month "," · 剩余 " to " · left "," · 缓存" to " · cached",
    "确认创建私有仓库 " to "Create private repository ","将向 " to "Sync to ",
    " 同步本机航班、自定义资料、颜色和删除记录。" to " including flights, custom data, colors and deletions.",
    "恢复  " to "Restore  ","本机备份" to "Backups","上次同步 " to "Last sync ",
    "已删除 " to "Deleted ","撤销" to "Undo","最长 " to "Longest ","最短 " to "Shortest ",
    "最大延误 " to "Most delayed ","计划 " to "Plan ","实际 " to "Actual "," 天" to "d",
    "偏差 " to "Difference ","实际飞行 " to "Actual ","实际时长 " to "Actual duration ",
    "准点 " to "On time ","提前 " to "Early ","延误 " to "Delayed ","共 " to "Total ",
    "有记录" to " recorded","经济舱" to "Economy","商务舱" to "Business","头等舱" to "First",
    "确定删除 " to "Delete "," 的记录？" to "?","飞常准" to "VariFlight","连接成功" to "Connected"
)

@Composable fun tr(value:String):String {
    if(!English.current) return value
    val table=Labels.current
    if(table.has(value)) return table.getString(value)
    return remember(value) { phrases.fold(value) { s,(zh,en) -> s.replace(zh,en) } }
}

@Composable fun Label(text:String,modifier:Modifier=Modifier,color:Color=Color.Unspecified,
    fontSize:TextUnit=TextUnit.Unspecified,fontWeight:FontWeight?=null,lineHeight:TextUnit=TextUnit.Unspecified,
    maxLines:Int=Int.MAX_VALUE,style:TextStyle=LocalTextStyle.current) {
    Text(tr(text),modifier,color=color,fontSize=fontSize,fontWeight=fontWeight,lineHeight=lineHeight,maxLines=maxLines,style=style)
}
