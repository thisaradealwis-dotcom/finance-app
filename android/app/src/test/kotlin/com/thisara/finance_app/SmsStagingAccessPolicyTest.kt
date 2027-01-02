package com.thisara.finance_app

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SmsStagingAccessPolicyTest {
    @Test fun appLockOffAllowsStagingAccess() {
        assertTrue(SmsStagingAccessPolicy.canAccess(false, false, false, true))
    }

    @Test fun enabledAppLockRequiresAuthenticatedSecureUnlockedDevice() {
        assertFalse(SmsStagingAccessPolicy.canAccess(true, false, true, false))
        assertFalse(SmsStagingAccessPolicy.canAccess(true, true, false, false))
        assertFalse(SmsStagingAccessPolicy.canAccess(true, true, true, true))
        assertTrue(SmsStagingAccessPolicy.canAccess(true, true, true, false))
    }

    @Test fun sessionExpiresAtSixtySecondsInBackground() {
        assertFalse(SmsStagingAccessPolicy.shouldExpireSession(true, 100L, 60_099L))
        assertTrue(SmsStagingAccessPolicy.shouldExpireSession(true, 100L, 60_100L))
        assertFalse(SmsStagingAccessPolicy.shouldExpireSession(false, 100L, 60_100L))
        assertFalse(SmsStagingAccessPolicy.shouldExpireSession(true, 0L, 60_100L))
    }
}
