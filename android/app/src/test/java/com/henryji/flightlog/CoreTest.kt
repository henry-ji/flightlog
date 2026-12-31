package com.henryji.flightlog

import com.henryji.flightlog.core.*
import org.json.*
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class CoreTest {
    private val catalog=JSONObject(File("../../ios/FlightLog/Catalog.json").readText())
    private val empty=Book(JSONObject("""{"flights":[]}"""),catalog)
    private fun sample()=JSONObject("""{"num":"CA1234","date":"2026-01-10","dep":"PEK","arr":"SHA",
        "depTime":"23:00","arrTime":"01:15","depTimeAct":"23:25","arrTimeAct":"01:35","bookingClass":"Y"}""")
    @Test fun midnight() {
        val book=Book(empty.saveFlight(sample()),catalog)
        val f=book.flights.single()
        assertEquals(135,f.minutes)
        assertEquals(20,f.raw.getInt("arrDelayMin"))
        assertEquals(130,f.raw.getInt("actualDurationMin"))
        assertTrue(f.km in 1000..1200)
        assertEquals("Y",f["bookingClass"])
        assertTrue(book.change(f.id).getJSONObject("deleted").has(f.id))
    }
    @Test fun dateLine() {
        val row=sample().put("dep","NRT").put("arr","LAX").put("depTime","17:00").put("arrTime","10:00")
        assertEquals(600,Book(empty.saveFlight(row),catalog).flights.single().minutes)
    }
    @Test fun geometry() {
        val a=direction(0.0,179.0)
        val b=direction(0.0,-179.0)
        assertEquals(-1.0,a.arc(b)[64].x,1e-7)
        assertTrue(a.arc(a * -1.0).all { it.dot(it).isFinite() })
    }
    @Test(expected=IllegalArgumentException::class) fun duplicate() {
        val row=sample().put("id","same")
        Book(JSONObject().put("flights",JSONArray().put(row).put(row)),catalog)
    }
}
