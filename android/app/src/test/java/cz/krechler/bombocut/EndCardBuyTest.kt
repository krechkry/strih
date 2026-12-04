package cz.krechler.bombocut

import cz.krechler.bombocut.app.Purchases.Access
import cz.krechler.bombocut.editor.EndCardBuy
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** "Buy for %@ to keep it off" on the export page (iOS ExportSheet endCardGroup). */
class EndCardBuyTest {
    @Test fun buyButton() {
        assertTrue(EndCardBuy.showBuy(Access.Trial(0)))
        assertTrue(EndCardBuy.showBuy(Access.Expired))
        assertTrue(EndCardBuy.showBuy(Access.New))
        assertFalse(EndCardBuy.showBuy(Access.Owned))
        assertFalse(EndCardBuy.showBuy(Access.Checking))
    }

    @Test fun boughtHereTurnsItOff() {
        assertTrue(EndCardBuy.keepOff(true, Access.Owned))
        assertFalse(EndCardBuy.keepOff(false, Access.Owned))      // bought elsewhere: the saved choice stays
        assertFalse(EndCardBuy.keepOff(true, Access.Trial(0)))   // not bought (yet)
    }
}
