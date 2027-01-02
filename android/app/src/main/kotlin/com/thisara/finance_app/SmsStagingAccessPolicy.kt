package com.thisara.finance_app

/** Pure policy used by the native staging channel and its regression tests. */
internal object SmsStagingAccessPolicy {
    fun canAccess(
        appLockEnabled: Boolean,
        sessionUnlocked: Boolean,
        deviceSecure: Boolean,
        deviceLocked: Boolean,
    ): Boolean = !appLockEnabled || (sessionUnlocked && deviceSecure && !deviceLocked)

    fun shouldExpireSession(
        appLockEnabled: Boolean,
        pausedAtElapsedMs: Long,
        nowElapsedMs: Long,
    ): Boolean = appLockEnabled && pausedAtElapsedMs > 0L &&
        nowElapsedMs - pausedAtElapsedMs >= SESSION_TIMEOUT_MS

    private const val SESSION_TIMEOUT_MS = 60_000L
}
