package com.thisara.finance_app

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters

/**
 * Deliberately disabled security stub.
 *
 * Background scanning remains disabled until the separately
 * approved encrypted-staging design is implemented and verified.
 *
 * Foreground, user-initiated SMS reading is handled by MainActivity and the
 * authenticated app flow. This worker never reads SMS, opens a database, or
 * writes files/preferences.
 */
@Deprecated("Background SMS scanning is disabled until encrypted staging is implemented.")
class WeeklySmsWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result = Result.success()
}
