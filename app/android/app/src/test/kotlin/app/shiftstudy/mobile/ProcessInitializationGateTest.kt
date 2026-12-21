package app.shiftstudy.mobile

import org.junit.Assert.assertEquals
import org.junit.Test

class ProcessInitializationGateTest {
    @Test
    fun initializerRunsOnlyOnceForTheLifetimeOfTheProcess() {
        val gate = ProcessInitializationGate()
        var calls = 0

        gate.initialize { calls++ }
        gate.initialize { calls++ }

        assertEquals(1, calls)
    }

    @Test
    fun failedInitializationCanBeRetried() {
        val gate = ProcessInitializationGate()
        var calls = 0

        runCatching {
            gate.initialize {
                calls++
                error("temporary initializer failure")
            }
        }
        gate.initialize { calls++ }

        assertEquals(2, calls)
    }
}
