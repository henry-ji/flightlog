package com.henryji.flightlog.data

import android.content.SharedPreferences
import org.json.*
import java.time.*
import java.util.Base64

private fun JSONObject.s(k:String)=if(isNull(k)) "" else optString(k)
private class Quota:Exception("飞常准额度不足或密钥已停用")
private class Session:Exception("飞常准会话无效")
class Lookup(private val http:Http,private val usage:SharedPreferences?=null) {
    private val cache=linkedMapOf<String,Pair<Long,JSONObject>>()
    private val month get()=YearMonth.now().toString()
    fun count(name:String)=usage?.getInt("$name.$month",0) ?: 0
    fun remaining()=usage?.getString("remaining.$month",null)
    private fun record(name:String) { usage?.edit()?.putInt("$name.$month",count(name)+1)?.apply() }
    private fun adb(path:String,key:String):Any {
        val host="aerodatabox.p.rapidapi.com"
        val r=http.send("https://$host/$path",mapOf("x-rapidapi-key" to key,"x-rapidapi-host" to host))
        record("adb")
        (r.headers["x-ratelimit-requests-remaining"] ?: r.headers["x-ratelimit-units-remaining"])?.let {
            usage?.edit()?.putString("remaining.$month",it)?.apply()
        }
        when(r.code) {
            401,403 -> error("请检查 RapidAPI 密钥及订阅")
            429 -> error("AeroDataBox 额度不足")
            204,404 -> error("查无此航班")
        }
        return JSONTokener(r.ok().text).nextValue()
    }
    private fun vf(key:String,tool:String?,args:JSONObject=JSONObject()):Any {
        require(key.isNotBlank()) { "请先配置飞常准密钥" }
        var sid:String?=null
        fun rpc(method:String,params:JSONObject?=null,id:Int?=2):JSONObject {
            val payload=JSONObject().put("jsonrpc","2.0").put("id",id).put("method",method).put("params",params)
            val headers=mutableMapOf("Accept" to "application/json, text/event-stream","Authorization" to "Bearer $key")
            sid?.let { headers["Mcp-Session-Id"]=it }
            val r=http.send("https://c-gw.variflight.com/chat_message/mcp/api",headers,payload)
            if(r.code in listOf(400,404,406) && r.text.contains("session",true)) throw Session()
            if(r.code in listOf(402,403)) throw Quota()
            if(r.code==401) error("飞常准密钥无效")
            r.ok()
            r.headers["Mcp-Session-Id"]?.let { sid=it }
            val msg=if(r.text.trimStart().startsWith("{")) r.obj() else r.text.lineSequence()
                .filter { it.startsWith("data:") }.mapNotNull { runCatching { JSONObject(it.drop(5)) }.getOrNull() }
                .lastOrNull { it.has("result") || it.has("error") } ?: JSONObject()
            val result=msg.obj("result")
            val content=result.optJSONArray("content")
            val text=(0 until (content?.length() ?: 0)).mapNotNull { content?.optJSONObject(it) }
                .firstOrNull { it.s("type")=="text" }?.s("text").orEmpty()
            if(msg.has("error") || result.optBoolean("isError") || text.startsWith("Error executing tool")) {
                val reason=msg.obj("error").s("message")+text
                if(reason.contains("session",true)) throw Session()
                if(Regex("余额|额度|积分|欠费|不足|balance|credit|quota|insufficient|payment",RegexOption.IGNORE_CASE).containsMatchIn(reason)) throw Quota()
                error("飞常准查询失败，请检查密钥及输入")
            }
            if(text.isNotEmpty()) result.put("_text",text)
            return result
        }
        fun invoke()=if(tool==null) rpc("tools/list") else rpc("tools/call",JSONObject().put("name",tool).put("arguments",args))
        val result=try { invoke() } catch(_:Session) {
            rpc("initialize",JSONObject("""{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"flightlog","version":"1.0"}}"""),1)
            rpc("notifications/initialized",id=null)
            invoke()
        }
        require(result.length()>0) { "飞常准没有返回内容" }
        if(tool==null) return result
        record("vf")
        if(!result.isNull("structuredContent")) return result.get("structuredContent")
        return JSONTokener(result.s("_text")).nextValue()
    }
    fun probe(provider:String,key:String) {
        require(key.isNotBlank()) { "请填写密钥" }
        if(provider=="vf") vf(key,null) else adb("airports/iata/PEK",key)
    }
    fun airport(code:String,key:String):JSONObject {
        require(code.matches(Regex("[A-Z]{3}"))) { "请输入机场三字码" }
        val item=(vf(key,"getAirportInfoByCode",JSONObject().put("code",code)) as JSONObject).obj("item").obj("baseInfo")
        return JSONObject().put("code",code).put("name",item.s("cname").ifEmpty { item.s("name") })
            .put("city",item.s("city")).put("country",item.s("country")).put("lat",item.getDouble("lat"))
            .put("lon",item.getDouble("lon")).put("tz",item.optDouble("offsetTime",0.0)/3600)
    }
    fun logo(code:String):String {
        require(code.matches(Regex("[A-Z0-9]{2}")))
        val request=okhttp3.Request.Builder().url("https://images.kiwi.com/airlines/64x64/$code.png").build()
        return okhttp3.OkHttpClient().newCall(request).execute().use {
            val bytes=it.peekBody(250000).bytes()
            require(it.isSuccessful && bytes.size<250000 && bytes.take(8)==listOf<Byte>(-119,80,78,71,13,10,26,10)) { "没有找到航司标志" }
            "data:image/png;base64,"+Base64.getEncoder().encodeToString(bytes)
        }
    }
    @Synchronized fun flight(number:String,date:String,vfKey:String,adbKey:String):JSONObject {
        val num=number.uppercase().replace(" ","")
        require(num.matches(Regex("[A-Z0-9]{2,3}[0-9]{1,5}[A-Z]?"))) { "请检查航班号" }
        val old=LocalDate.parse(date)<LocalDate.now().minusDays(365)
        val now=System.currentTimeMillis()
        cache[num+date]?.let { if(now-it.first<600000) return JSONObject(it.second.toString()).put("cached",true) }
        var vfData:Any?=null
        if(vfKey.isNotEmpty()) try {
            vfData=vf(vfKey,"getFlightStatus",JSONObject().put("fnum",num).put("date",date))
        } catch(e:Quota) { if(old || adbKey.isBlank()) throw e }
        val useVF=vfData!=null
        val data=vfData ?: run {
            require(!old) { "超过一年的航班需要飞常准密钥" }
            require(adbKey.isNotBlank()) { "请先在设置中配置查询密钥" }
            adb("flights/number/$num/$date",adbKey)
        }
        val obj=data as? JSONObject
        val rows=(data as? JSONArray) ?: obj?.optJSONArray("items") ?: obj?.optJSONArray("data")
        val f=checkNotNull(rows?.optJSONObject(0) ?: obj) { "未查到该航班" }
        val row=JSONObject().put("source",if(useVF) "飞常准" else if(vfKey.isEmpty()) "AeroDataBox" else "AeroDataBox · 自动回退")
            .put("status",f.s(if(useVF) "FlightState" else "status"))
        for((side,prefix) in listOf("departure" to "Dep","arrival" to "Arr")) {
            val k=prefix.lowercase()
            val part=f.obj(side)
            val code=if(useVF) f.s("Flight"+prefix+"code") else part.obj("airport").s("iata")
            require(code.isNotBlank()) { "未取得完整起降机场" }
            row.put(k,code.uppercase()).put(k+"Terminal",if(useVF) f.s("Flight"+prefix+"Terminal") else part.s("terminal"))
            for(actual in listOf(false,true)) {
                val raw=if(useVF) f.s("Flight"+prefix+"time"+(if(actual) "" else "Plan")+"Date")
                    else part.obj(if(actual) "actualTime" else "scheduledTime").s("local")
                val t=Regex("[0-9]{1,2}:[0-9]{2}").find(raw)?.value?.padStart(5,'0').orEmpty()
                row.put(k+if(actual) "TimeAct" else "Time",t)
            }
        }
        row.put("aircraft",if(useVF) f.s("miniAirplaneModels").ifBlank { f.s("generic") } else f.obj("aircraft").s("model"))
            .put("reg",if(useVF) f.s("aircraftNumber") else f.obj("aircraft").s("reg"))
            .put("airlineName",if(useVF) f.s("FlightCompany") else f.obj("airline").s("name"))
        if(cache.size>=60) cache.remove(cache.keys.first())
        cache[num+date]=now to row
        return row
    }
}
