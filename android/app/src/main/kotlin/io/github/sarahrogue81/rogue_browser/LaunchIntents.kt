package io.github.sarahrogue81.rogue_browser

import android.content.Intent
import android.net.Uri

/**
 * Android can start the browser again with the intent that first opened its
 * window, long after that link was opened. Taken at its word, the link would
 * open again on every such start. Those starts become a plain launch, as
 * Chrome makes them (IntentHandler.rewriteFromHistoryIntent):
 * - from Recents (FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY);
 * - an activity rebuilt with its saved state;
 * - Googlebook OS's desktop putting its windows back (after an update, a
 *   restart or the app being stopped): System UI launches the window's first
 *   intent again, fresh.
 */
internal object LaunchIntents {
    const val SYSTEM_UI = "com.android.systemui"

    fun forStartup(intent: Intent, recreated: Boolean, referrer: Uri?): Intent {
        if (!startsPlain(intent.flags, intent.action, recreated, referrer?.scheme, referrer?.host)) {
            return intent
        }
        return Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_LAUNCHER)
            flags = intent.flags
            component = intent.component
            `package` = intent.`package`
        }
    }

    /** Whether a start with this intent is to be a plain launch (see above). */
    fun startsPlain(
        flags: Int,
        action: String?,
        recreated: Boolean,
        referrerScheme: String?,
        referrerHost: String?,
    ): Boolean {
        val fromHistory = flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        val restoredWindow = action == Intent.ACTION_VIEW &&
            referrerScheme == "android-app" &&
            referrerHost == SYSTEM_UI
        return fromHistory || recreated || restoredWindow
    }
}
