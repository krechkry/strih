package cz.krechler.bombocut

import cz.krechler.bombocut.app.PurchaseRules
import cz.krechler.bombocut.app.Purchases
import cz.krechler.bombocut.app.Purchases.Access
import cz.krechler.bombocut.app.StoreItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** When BOMBOCUT is bought, when it stops being, and the free week (app/PurchaseRules.kt). */
class PurchaseRulesTest {
    private val paid = listOf(StoreItem(listOf(Purchases.fullID), paid = true))
    private val pending = listOf(StoreItem(listOf(Purchases.fullID), paid = false))
    private val other = listOf(StoreItem(listOf("cz.krechler.bombocut.other"), paid = true))
    private fun owned(before: Boolean, items: List<StoreItem>, ok: Boolean = true, online: Boolean = true, current: Boolean = true) =
        PurchaseRules.owned(before, ok, items, online, current)

    @Test fun boughtUnlocks() {
        assertTrue(owned(before = false, paid))
        assertTrue(owned(before = true, paid))
        assertTrue(owned(before = false, pending + paid))
        // Play knows it offline too (a reinstall on a plane)
        assertTrue(owned(before = false, paid, online = false))
    }

    @Test fun moneyBackLocks() {
        assertFalse(owned(before = true, emptyList()))
        assertFalse(owned(before = true, other))
    }

    @Test fun noAnswerKeepsIt() {
        assertTrue(owned(before = true, emptyList(), ok = false))
        assertTrue(owned(before = true, emptyList(), ok = false, online = false))
        assertTrue(owned(before = true, emptyList(), online = false))
        // asked before the purchase went through, answered after it
        assertTrue(owned(before = true, emptyList(), current = false))
        // and nothing comes for free
        assertFalse(owned(before = false, emptyList(), ok = false))
        assertFalse(owned(before = false, paid, ok = false))
    }

    @Test fun pendingIsNotBought() {
        assertFalse(owned(before = false, pending))
        assertFalse(owned(before = true, pending))
        assertTrue(owned(before = true, pending, online = false))
        assertFalse(PurchaseRules.paid(pending))
    }

    @Test fun theFreeWeek() {
        val start = 1_800_000_000_000L; val day = 24L * 60 * 60 * 1000
        assertEquals(Access.New, PurchaseRules.access(false, 0, start))
        assertEquals(Access.Trial(start + 7 * day), PurchaseRules.access(false, start, start))
        assertEquals(Access.Trial(start + 7 * day), PurchaseRules.access(false, start, start + 7 * day - 1))
        assertEquals(Access.Expired, PurchaseRules.access(false, start, start + 7 * day))
        assertEquals(Access.Owned, PurchaseRules.access(true, start, start + 70 * day))
        // the money went back: the week goes on from where it started, it doesn't start again
        assertEquals(Access.Expired, PurchaseRules.access(owned(before = true, emptyList()), start, start + 30 * day))
    }
}
