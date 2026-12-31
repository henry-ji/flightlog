package com.henryji.flightlog.core

import java.io.OutputStream
import java.util.zip.*

fun aircraftCode(raw:String):String {
    val s=raw.uppercase().replace(" ","")
    val variant=Regex("(?<=-)[0-9]{1,2}(?=00)").find(s)?.value.orEmpty()
    val neo=Regex("NEO|NX|ACF|N$").containsMatchIn(s)
    val model=Regex("A3[0-9]{2}|7[0-9]{2}").find(s)?.value.orEmpty()
    return when {
        s.contains("ARJ21") || s.contains("C909") -> "ARJ"
        s in listOf("A20N","32N") -> "20N"
        s in listOf("A21N","32Q") -> "21N"
        s=="31N" -> "19N"
        s.matches(Regex("[A-Z0-9]{3}")) -> s
        model in listOf("A319","A320","A321") && neo -> model.takeLast(2)+"N"
        model=="A330" && (neo || variant in listOf("8","9")) -> if(variant=="9") "339" else "338"
        model=="A350" -> if(variant=="10") "351" else "359"
        model=="A380" -> "388"
        model=="737" && "MAX" in s -> "7M"+(Regex("MAX([0-9]+)").find(s)?.groupValues?.get(1) ?: "8").replace("10","J")
        model=="777" -> when { "LR" in s -> "77L"; variant=="3" && "ER" in s -> "77W"; else -> "77"+variant.ifBlank { "2" } }
        model=="787" -> when { "-10" in s -> "781"; "-9" in s -> "789"; else -> "788" }
        model=="747" && "SP" in s -> "74L"
        variant.length==1 && (model.startsWith("7") || model in listOf("A330","A340")) -> model.takeLast(3).take(2)+variant
        else -> model.takeLast(3)
    }
}
object Excel {
    private val header="日期 航班号 实际承运航司 出发时间 到达时间 出发机场 到达机场 经停机场 机型 注册号 舱位 子舱位代码 座位号 票价 备注".split(" ")
    private fun escape(s:String):String {
        require(s.length<=32767) { "单元格内容超过 Excel 字数限制" }
        return s.replace(Regex("[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f\\ufffe\\uffff]"),"")
            .replace(Regex("_x[0-9a-fA-F]{4}_")) { "_x005F"+it.value }
            .replace("&","&amp;").replace("<","&lt;").replace(">","&gt;")
    }
    fun write(rows:List<Flight>,output:OutputStream) {
        require(rows.size in 1..1048575) { "请检查导出航段数量" }
        val main="http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        val rel="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        fun link(kind:String,target:String)="""<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="$rel/$kind" Target="$target"/></Relationships>"""
        ZipOutputStream(output).use { zip ->
            fun entry(name:String,text:String) { zip.putNextEntry(ZipEntry(name)); zip.write(text.toByteArray()) }
            entry("[Content_Types].xml","""<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
                <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
                <Default Extension="xml" ContentType="application/xml"/>
                <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
                <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>""")
            entry("_rels/.rels",link("officeDocument","xl/workbook.xml"))
            entry("xl/workbook.xml","""<workbook xmlns="$main" xmlns:r="$rel"><sheets><sheet name="航迹" sheetId="1" r:id="rId1"/></sheets></workbook>""")
            entry("xl/_rels/workbook.xml.rels",link("worksheet","worksheets/sheet1.xml"))
            entry("xl/worksheets/sheet1.xml","""<worksheet xmlns="$main"><cols><col min="1" max="15" width="18" customWidth="1"/></cols><sheetData>""")
            fun row(n:Int,values:List<String>) {
                zip.write(buildString {
                    append("""<row r="$n">""")
                    values.forEachIndexed { i,s ->
                        val cell=('A'+i).toString()+n
                        if(i==13 && n>1) {
                            s.toDoubleOrNull()?.takeIf { it.isFinite() }?.let { append("""<c r="$cell"><v>$it</v></c>""") }
                        } else append("""<c r="$cell" t="inlineStr"><is><t xml:space="preserve">"""+escape(s)+"</t></is></c>")
                    }
                    append("</row>")
                }.toByteArray())
            }
            row(1,header)
            rows.forEachIndexed { i,f ->
                fun time(k:String)=f[k].ifBlank { f[k+"Act"] }.replace(":","").let { if(it.length==3) "0$it" else it.take(4) }
                row(i+2,listOf(f.date.replace("-",""),f.num,f["operatingAirline"].ifBlank { f.airline },
                    time("depTime"),time("arrTime"),f.dep,f.arr,f["stopover"],aircraftCode(f["aircraft"]),f["reg"],
                    f["cabin"].replace("商务舱","公务舱"),f["bookingClass"],f["seat"],f["price"],f["note"]))
            }
            zip.write("</sheetData></worksheet>".toByteArray())
        }
    }
}
