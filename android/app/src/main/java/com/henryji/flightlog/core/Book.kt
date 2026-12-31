package com.henryji.flightlog.core

import org.json.*
import java.time.*
import java.time.format.DateTimeFormatterBuilder
import java.util.UUID
import kotlin.math.*

fun stamp() = DateTimeFormatterBuilder().appendInstant(3).toFormatter().format(Instant.now())
fun JSONObject.str(key: String) = if (isNull(key)) "" else optString(key)
fun JSONObject.copyJson() = JSONObject(toString())

data class Vec(val x: Double, val y: Double, val z: Double) {
    fun dot(v: Vec) = x*v.x+y*v.y+z*v.z
    operator fun times(k: Double) = Vec(x*k,y*k,z*k)
    operator fun plus(v: Vec) = Vec(x+v.x,y+v.y,z+v.z)
    fun unit() = this * (1/sqrt(dot(this)))
    fun arc(b: Vec): List<Vec> {
        val angle = acos(dot(b).coerceIn(-1.0,1.0))
        val tangent = if (abs(sin(angle)) > 1e-8) (b + this * -cos(angle)).unit()
            else if (abs(z) < .99) Vec(-y,x,0.0).unit() else Vec(0.0,-z,y).unit()
        return (0..128).map { val t = angle*it/128; this*cos(t) + tangent*sin(t) }
    }
}

fun direction(lat: Double, lon: Double): Vec {
    val a = Math.toRadians(lat)
    val b = Math.toRadians(lon)
    return Vec(cos(a)*cos(b), cos(a)*sin(b), sin(a))
}

class Airport(o: JSONObject) {
    val code = o.getString("code")
    val country = o.str("country")
    val name = o.getString("name")
    val city = o.str("city").ifBlank { o.getString("name") }
    val lat = o.getDouble("lat")
    val lon = o.getDouble("lon")
    val vector = direction(lat,lon)
    val zone = o.get("tz").toString().let { s ->
        s.toDoubleOrNull()?.let { ZoneOffset.ofTotalSeconds((it*3600).roundToInt()) } ?: ZoneId.of(s)
    }
    init { require(lat in -90.0..90.0 && lon in -180.0..180.0) }
}

class Flight(val raw: JSONObject) {
    operator fun get(key: String) = raw.str(key)
    val id = get("id").ifBlank { UUID.randomUUID().toString().also { raw.put("id",it) } }
    val num = get("num")
    val date = get("date")
    val dep = get("dep")
    val arr = get("arr")
    val airline = get("airline").ifBlank { num.take(2) }
    val km = raw.optInt("distanceKm")
    val minutes = raw.optInt("durationMin")
    val route = listOf(dep,arr).sorted().joinToString("–")
    init {
        LocalDate.parse(date)
        for(field in listOf("num","date","id","dep","arr","airline","updatedAt","depTime","arrTime","depTimeAct","arrTimeAct"))
            if(!raw.isNull(field)) require(raw.get(field) is String) { "航班字段无效 $field" }
        for(field in listOf("durationMin","distanceKm","depDelayMin","arrDelayMin","actualDurationMin"))
            if(!raw.isNull(field)) require(raw.get(field) is Number && raw.getDouble(field)==raw.getInt(field).toDouble()) { "航班数值无效 $field" }
        require(num.isNotBlank() && dep.isNotBlank() && arr.isNotBlank() &&
            km in 0..100000 && minutes in 0..10080) { "无效航段 $num" }
        for (key in listOf("depDelayMin","arrDelayMin","actualDurationMin"))
            if (!raw.isNull(key)) require(raw.getInt(key) in -10080..10080)
    }
}

class Book(val json: JSONObject, base: JSONObject) {
    val airports = buildMap<String,Airport> {
        for (obj in listOfNotNull(base.getJSONObject("airports"),json.optJSONObject("customAirports")))
            for (key in obj.keys()) put(key,Airport(obj.getJSONObject(key)).also { require(it.code == key) })
    }
    val airlines = buildMap<String,JSONObject> {
        for (obj in listOfNotNull(base.getJSONObject("airlines"),json.optJSONObject("customAirlines")))
            for (key in obj.keys()) put(key,obj.getJSONObject(key))
    }
    fun color(code:String,secondary:Boolean=false):String {
        val suffix=if(secondary) "2" else ""
        return json.optJSONObject("airlineColors"+suffix)?.str(code).orEmpty().ifBlank {
            airlines[code]?.str("color"+suffix).orEmpty()
        }
    }
    val flights = json.getJSONArray("flights").let { rows ->
        List(rows.length()) { Flight(rows.getJSONObject(it)) }
            .sortedByDescending { it.date + it["depTime"] }
    }
    init {
        require(flights.distinctBy { it.id }.size == flights.size) { "航段 ID 重复" }
        for(k in listOf("customAirports","customAirlines","airlineColors","airlineColors2","fieldTs","deleted")) {
            if(!json.isNull(k)) {
                val obj=json.getJSONObject(k)
                for(key in obj.keys()) when(k) {
                    "customAirports" -> {
                        val airport=obj.getJSONObject(key)
                        require(key.matches(Regex("[A-Z0-9]{2,4}")) && airport.str("name").isNotBlank())
                        require(airport.get("lat") is Number && airport.get("lon") is Number)
                        for(field in listOf("name","city","country","code")) require(airport.get(field) is String)
                    }
                    "customAirlines" -> {
                        val airline=obj.getJSONObject(key)
                        for(field in listOf("name","short","color")) require(airline.get(field) is String)
                    }
                    else -> require(obj.get(key) is String) { "资料格式错误 $k" }
                }
            }
        }
    }

    fun saveFlight(row: JSONObject): JSONObject {
        val calculated=calculate(row)
        return change(Flight(calculated).id,calculated)
    }

    fun calculate(row:JSONObject):JSONObject {
        val a = airports[row.str("dep")]
        val b = airports[row.str("arr")]
        require(a != null && b != null && a != b) { "请填写两个不同且已收录的机场代码" }
        val num = row.str("num")
        require(num.matches(Regex("[A-Z0-9]{2}[0-9]+[A-Z]?"))) { "请检查航班号" }
        val fare=row.str("price")
        if(fare.isBlank()) row.remove("price") else {
            val price=fare.toDoubleOrNull()
            require(price!=null && price.isFinite() && price>=0) { "票价应为非负数" }
            row.put("price",price)
        }
        val day = LocalDate.parse(row.str("date"))
        for(k in listOf("depTime","arrTime","depTimeAct","arrTimeAct")) {
            val time=row.str(k)
            if(time.isNotBlank()) {
                val padded=when {
                    time.matches(Regex("[0-9]{3,4}")) -> time.padStart(4,'0').let { it.take(2)+":"+it.takeLast(2) }
                    else -> time.padStart(5,'0')
                }
                require(padded.matches(Regex("([01][0-9]|2[0-3]):[0-5][0-9]"))) { "起降时间请使用 HH:mm 格式" }
                row.put(k,padded)
            } else require(k.endsWith("Act")) { "请填写计划起降时间" }
        }
        fun time(key: String, airport: Airport) = day.atTime(LocalTime.parse(row.str(key))).atZone(airport.zone)
        val start = time("depTime",a)
        val end = time("arrTime",b)
        val arrival = (-1L..2L).map { end.plusDays(it) }.first { it.isAfter(start) }
        fun actual(key: String, airport: Airport, plan: ZonedDateTime): ZonedDateTime? {
            if (row.str(key).isBlank()) return null
            val t = time(key,airport)
            return (-2L..3L).map { t.plusDays(it) }.minBy { abs(it.toEpochSecond()-plan.toEpochSecond()) }
        }
        val off = actual("depTimeAct",a,start)
        val land = actual("arrTimeAct",b,arrival)
        row.put("airlineName",airlines[num.take(2)]?.str("name") ?: row.str("airlineName")).put("airline",num.take(2)).put("updatedAt",stamp())
            .put("durationMin",Duration.between(start,arrival).toMinutes())
            .put("distanceKm",(6371*acos(a.vector.dot(b.vector).coerceIn(-1.0,1.0))).roundToInt())
            .put("depDelayMin",off?.let { Duration.between(start,it).toMinutes() })
            .put("arrDelayMin",land?.let { Duration.between(arrival,it).toMinutes() })
            .put("actualDurationMin",if (off == null || land == null) null else
                Duration.between(off,land).toMinutes().let { if (it > 0) it else it%1440+1440 })
        return row
    }

    fun change(id: String, row: JSONObject? = null): JSONObject {
        val next = json.copyJson()
        val removed = next.optJSONObject("deleted") ?: JSONObject()
        val rows = JSONArray(flights.filter { it.id != id }.map { it.raw })
        if (row == null) removed.put(id,stamp()) else {
            rows.put(row)
            removed.remove(id)
        }
        return next.put("deleted",removed).put("flights",rows)
    }
}
