package cz.krechler.bombocut

import cz.krechler.bombocut.app.UIMode
import cz.krechler.bombocut.home.Onboarding
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.MemorySettings
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class OnboardingTest {
    @Before fun fresh() { Defaults.store = MemorySettings(); UIMode.forget() }
    @After fun back() { UIMode.forget() }

    @Test fun onceForEverybody() {
        for (newcomer in listOf(true, false)) {
            Defaults.store = MemorySettings()
            Onboarding.load(allowed = false, newcomer = newcomer); assertFalse(Onboarding.due)
            // also somebody who already has projects, the first time after the update
            Onboarding.load(allowed = true, newcomer = newcomer); assertTrue(Onboarding.due)
            // closed in the middle: it comes again
            Onboarding.load(allowed = true, newcomer = newcomer); assertTrue(Onboarding.due)
            Onboarding.finish(); assertFalse(Onboarding.due)
            Onboarding.load(allowed = true, newcomer = newcomer); assertFalse(Onboarding.due)
        }
    }

    @Test fun aNewcomerStartsFromBasic() {
        Onboarding.load(allowed = true, newcomer = true); Onboarding.startMode()
        assertEquals(UIMode.basic, UIMode.current)
    }

    @Test fun whoHasProjectsKeepsTheWholeEditor() {
        Onboarding.load(allowed = true, newcomer = false); Onboarding.startMode()
        assertEquals(UIMode.pro, UIMode.current)
        // and what somebody picked is never changed
        for (m in UIMode.entries) { UIMode.current = m; Onboarding.startMode(); assertEquals(m, UIMode.current) }
    }
}
