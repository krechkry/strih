package cz.krechler.bombocut

import cz.krechler.bombocut.home.Onboarding
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.MemorySettings
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OnboardingTest {
    @Test fun onlyTheFirstStart() {
        Defaults.store = MemorySettings()
        Onboarding.load(allowed = false, newcomer = true); assertFalse(Onboarding.due)
        // somebody who already has projects isn't asked
        Onboarding.load(allowed = true, newcomer = false); assertFalse(Onboarding.due)
        Onboarding.load(allowed = true, newcomer = true); assertTrue(Onboarding.due)
        Onboarding.finish(); assertFalse(Onboarding.due)
        Onboarding.load(allowed = true, newcomer = true); assertFalse(Onboarding.due)
    }
}
