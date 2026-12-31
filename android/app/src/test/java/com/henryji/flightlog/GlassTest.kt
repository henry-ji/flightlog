package com.henryji.flightlog

import com.henryji.flightlog.ui.frost
import org.junit.Assert.*
import org.junit.Test

class GlassTest {
    @Test fun constantFieldKeepsItsColorEvenAtCorners() {
        val source=IntArray(15) { 0xff2481cd.toInt() }
        val blurred=source.copyOf()
        frost(blurred,3,5,9)
        assertArrayEquals(source,blurred)
    }

    @Test fun blurDoesNotWrapAtRowBoundaries() {
        val pixels=IntArray(9*7)
        pixels[9*3]=0xffff0000.toInt()
        frost(pixels,9,7,1)
        assertEquals(0xff000000.toInt(),pixels[9*3-1])
        assertTrue((pixels[9*3+1] shr 16 and 255) in 1..254)
        assertTrue(pixels.all { (it and 65535)==0 })
    }
}
