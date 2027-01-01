package info.breisner.rensi.iptv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceRulesTest {
    private val busy = 8
    private val client = 5
    private val noMatch = 7
    private val noLanguage = 12

    @Test
    fun `a busy recogniser is retried, and the session stays alive meanwhile`() {
        val rules = VoiceRules()
        rules.begin(4, "es-PE")
        assertEquals(300L, rules.retryAfter(busy))
        assertEquals(4, rules.session)
        assertEquals("es-PE", rules.locale)
        assertEquals(700L, rules.retryAfter(busy))
        assertEquals(1500L, rules.retryAfter(client))
        assertNull(rules.retryAfter(busy))
    }

    @Test
    fun `each dictation has its own retries`() {
        val rules = VoiceRules()
        for (id in 1..10) {
            rules.begin(id, null)
            assertEquals(300L, rules.retryAfter(busy))
            assertEquals(id, rules.session)
            rules.ready()
            rules.end()
            assertEquals(0, rules.session)
        }
    }

    @Test
    fun `nothing is retried once listening, nor after cancelling`() {
        val rules = VoiceRules()
        rules.begin(1, "es")
        rules.ready()
        assertNull(rules.retryAfter(busy))
        assertNull(rules.retryAfter(noMatch))
        rules.begin(2, "es")
        rules.end()
        assertNull(rules.retryAfter(busy))
    }

    @Test
    fun `an unknown language falls back to the service default, once`() {
        val rules = VoiceRules()
        rules.begin(1, "tlh")
        assertEquals(0L, rules.retryAfter(noLanguage))
        assertNull(rules.locale)
        assertNull(rules.retryAfter(noLanguage))
    }

    @Test
    fun `codes`() {
        assertEquals("no_match", VoiceRules.codeOf(6))
        assertEquals("no_match", VoiceRules.codeOf(noMatch))
        assertEquals("network", VoiceRules.codeOf(1))
        assertEquals("network", VoiceRules.codeOf(2))
        assertEquals("failed", VoiceRules.codeOf(busy))
    }

    @Test
    fun `one refusal is not for good, the second is`() {
        assertFalse(VoiceRules.declinedForGood(true, false, true, 3000))
        assertTrue(VoiceRules.declinedForGood(true, true, false, 3000))
        // Closed with BACK, or interrupted.
        assertFalse(VoiceRules.declinedForGood(true, false, false, 3000))
        assertFalse(VoiceRules.declinedForGood(false, true, false, 3000))
        // Answered without showing anything.
        assertTrue(VoiceRules.declinedForGood(true, false, false, 60))
    }
}
