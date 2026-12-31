package com.henryji.flightlog

import com.henryji.flightlog.core.*
import com.henryji.flightlog.data.*
import java.io.*
import java.util.*
import java.util.zip.*
import okhttp3.*
import org.json.*
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate
import okhttp3.ResponseBody.Companion.toResponseBody

class ServiceTest {
    private val base=JSONObject(File("../../ios/FlightLog/Catalog.json").readText())
    private fun book(note:String=""):Book {
        val f=JSONObject("""{"num":"CA99","date":"2026-01-01","dep":"PEK","arr":"SHA","id":"test","airline":"CA","updatedAt":"2026-01-01T00:00:00.000Z","price":123.5}""")
        return Book(JSONObject().put("flights",JSONArray().put(f.put("note",note))),base)
    }
    private fun http(reply:(Request)->Pair<Int,String>)=Http(OkHttpClient.Builder().addInterceptor { chain ->
        val (code,data)=reply(chain.request())
        Response.Builder().request(chain.request()).code(code).protocol(Protocol.HTTP_1_1).message("fixture").body(data.toResponseBody()).build()
    }.build())
    @Test fun mergeTiesAndDelete() {
        val a=book("local")
        val b=book("remote")
        b.json.put("airlineColors",JSONObject().put("CA","#123456"))
        val result=mergeBooks(a,b,base)
        assertEquals("local",result.flights.single()["note"])
        assertEquals("#123456",result.color("CA"))
        assertTrue(mergeBooks(a,Book(b.change("test"),base),base).flights.isEmpty())
    }
    @Test fun rejectPublic() {
        var calls=0
        val api=GitHub("test",http { calls++; 200 to """{"private":false}""" })
        assertThrows(IllegalArgumentException::class.java) { api.sync("user/test",book(),base,JSONObject()) }
        assertEquals(1,calls)
    }
    @Test fun conflictAndSettingsPrivacy() {
        var writes=0
        val api=GitHub("test",http { request ->
            when {
                request.method=="PUT" -> {
                    writes++
                    val buffer=okio.Buffer()
                    request.body!!.writeTo(buffer)
                    val body=JSONObject(buffer.readUtf8())
                    val payload=String(Base64.getDecoder().decode(body.getString("content")))
                    assertFalse(payload.contains("secret"))
                    if(writes==1) 409 to "" else 200 to "{}"
                }
                request.url.encodedPath.endsWith("/test") -> 200 to """{"private":true}"""
                else -> 404 to ""
            }
        })
        val shared=JSONObject("""{"vals":{"vfKey":"secret","panDir":"right"},"updatedAt":"2026"}""")
        assertEquals("right",api.sync("user/test",book(),base,shared).second.obj("vals").str("panDir"))
        assertEquals(3,writes)
    }
    @Test fun vfSessionAndCache() {
        var count=0
        val service=Lookup(http {
            count++
            when(count) {
                1 -> 400 to "invalid session"
                2 -> 200 to """{"result":{}}"""
                3 -> 202 to ""
                else -> 200 to """data: {"result":{"structuredContent":{"items":[{"FlightDepcode":"PEK","FlightArrcode":"SHA","FlightDeptimePlanDate":"9:25"}]}}}"""
            }
        })
        val day=LocalDate.now().toString()
        assertEquals("09:25",service.flight("CA99",day,"key","").str("depTime"))
        assertTrue(service.flight("CA99",day,"key","").getBoolean("cached"))
        assertEquals(4,count)
    }
    @Test fun quotaFallback() {
        val service=Lookup(http {
            if(it.url.host.contains("variflight")) 402 to "" else {
                assertNull(it.header("Authorization"))
                200 to """[{"departure":{"airport":{"iata":"NRT"}},"arrival":{"airport":{"iata":"LAX"},"actualTime":{"local":"2026-01-01 13:40"}}}]"""
            }
        })
        val f=service.flight("NH9",LocalDate.now().toString(),"key","other")
        assertEquals("13:40",f.str("arrTimeAct"))
        assertEquals("NRT",f.str("dep"))
    }
    @Test fun excelTextAndPrice() {
        val bytes=ByteArrayOutputStream()
        Excel.write(book("=1+2 & <test>").flights,bytes)
        val zip=ZipInputStream(bytes.toByteArray().inputStream())
        var count=0
        while(true) {
            val name=zip.nextEntry?.name ?: break
            count++
            val xml=String(zip.readBytes())
            javax.xml.parsers.DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(xml.byteInputStream())
            if(name.endsWith("sheet1.xml")) {
                assertTrue(xml.contains("<v>123.5</v>"))
                assertTrue(xml.contains("=1+2 &amp; &lt;test&gt;"))
                assertFalse(xml.contains("<f>"))
            }
        }
        assertEquals(5,count)
        assertEquals("77W",aircraftCode("B777-300ER"))
    }
    @Test fun localClockAndPrice() {
        val b=book()
        val row=b.flights.single().raw.copyJson().put("depTime","930").put("arrTime","11:30").put("price","355.50")
        val saved=Book(b.saveFlight(row),base).flights.single()
        assertEquals(120,saved.minutes)
        assertEquals("09:30",saved["depTime"])
        assertTrue(saved.raw.get("price") is Number)
        assertThrows(IllegalArgumentException::class.java) { b.saveFlight(row.put("depTime","24:00")) }
    }
    @Test fun malformedCatalogCannotEraseLocalData() {
        val data=book().json.put("customAirports",JSONArray())
        assertThrows(JSONException::class.java) { Book(data,base) }
    }
    @Test fun newCatalogWins() {
        val local=book()
        local.json.put("airlineColors",JSONObject().put("CA","#ffffff"))
        val remote=book()
        remote.json.put("fieldTs",JSONObject().put("airlineColors","2026-03-01"))
        assertEquals(0,mergeBooks(local,remote,base).json.obj("airlineColors").length())
    }
}
