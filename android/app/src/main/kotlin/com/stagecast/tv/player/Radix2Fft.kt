package com.stagecast.tv.player

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Zero-allocation in-place radix-2 Cooley-Tukey FFT with precomputed
 * bit-reversal and twiddle factor tables.
 */
internal class Radix2Fft(val size: Int) {

    private val bitReverse: IntArray
    private val cosTable: FloatArray
    private val sinTable: FloatArray

    init {
        require(size > 0 && (size and (size - 1)) == 0) {
            "FFT size must be a positive power of 2, got $size"
        }

        val logN = Integer.numberOfTrailingZeros(size)
        bitReverse = IntArray(size) { i ->
            var x = i
            var rev = 0
            for (b in 0 until logN) {
                rev = (rev shl 1) or (x and 1)
                x = x ushr 1
            }
            rev
        }

        val halfSize = size ushr 1
        cosTable = FloatArray(halfSize)
        sinTable = FloatArray(halfSize)
        val angleScale = (2.0 * PI) / size
        for (k in 0 until halfSize) {
            val angle = angleScale * k
            cosTable[k] = cos(angle).toFloat()
            sinTable[k] = sin(angle).toFloat()
        }
    }

    /** Computes the forward DFT (e^{-j 2πkn/N}) in place. */
    fun forward(re: FloatArray, im: FloatArray) {
        transform(re, im, inverse = false)
    }

    /** Computes the inverse DFT (e^{+j 2πkn/N} / N) in place. */
    fun inverse(re: FloatArray, im: FloatArray) {
        transform(re, im, inverse = true)
        val invN = 1.0f / size
        for (i in 0 until size) {
            re[i] *= invN
            im[i] *= invN
        }
    }

    private fun transform(re: FloatArray, im: FloatArray, inverse: Boolean) {
        val n = size
        for (i in 0 until n) {
            val j = bitReverse[i]
            if (j > i) {
                val tmpRe = re[i]
                re[i] = re[j]
                re[j] = tmpRe
                val tmpIm = im[i]
                im[i] = im[j]
                im[j] = tmpIm
            }
        }

        var halfLen = 1
        while (halfLen < n) {
            val fullLen = halfLen shl 1
            val twiddleStep = n / fullLen
            var start = 0
            while (start < n) {
                var k = 0
                var twIdx = 0
                while (k < halfLen) {
                    val wr = cosTable[twIdx]
                    val wi = if (inverse) sinTable[twIdx] else -sinTable[twIdx]

                    val i0 = start + k
                    val i1 = i0 + halfLen
                    val r1 = re[i1]
                    val m1 = im[i1]
                    val tr = wr * r1 - wi * m1
                    val ti = wr * m1 + wi * r1

                    val r0 = re[i0]
                    val m0 = im[i0]
                    re[i1] = r0 - tr
                    im[i1] = m0 - ti
                    re[i0] = r0 + tr
                    im[i0] = m0 + ti

                    k++
                    twIdx += twiddleStep
                }
                start += fullLen
            }
            halfLen = fullLen
        }
    }
}
