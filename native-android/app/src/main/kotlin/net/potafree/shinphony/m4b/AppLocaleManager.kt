package net.potafree.shinphony.m4b

import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.LocaleList
import java.util.Locale
import net.potafree.shinphony.feature.settings.SupportedAppLanguages
import net.potafree.shinphony.m4a.AppPushBridge
import net.potafree.shinphony.platform.push.PushChannels

/**
 * Cross-API (API 30–36) per-app locale applicator:
 * - API 33+: applies `LocaleManager.applicationLocales` cleanly via the platform per-app locale API.
 * - API 30–32: persists the normalized language tag in private SharedPreferences and wraps
 *   `attachBaseContext` so all 8 supported locales render natively without blocking startup.
 * - Always refreshes localized notification channels (`PushChannels.ensureChannels`).
 */
object AppLocaleManager {
    private const val PREFS_NAME = "shinphony_locale_prefs"
    private const val KEY_LANGUAGE_TAG = "language_tag"

    fun readPersistedLanguageTag(context: Context): String? {
        val raw = runCatching {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(KEY_LANGUAGE_TAG, null)
        }.getOrNull()
        return SupportedAppLanguages.normalize(raw)
    }

    /**
     * Applies [languageTag] (`null` = System default) and refreshes localized notification channels.
     * Returns `true` if the persisted language tag changed from its previous value.
     */
    fun applyLanguageTag(context: Context, languageTag: String?): Boolean {
        val normalized = SupportedAppLanguages.normalize(languageTag)
        val previous = readPersistedLanguageTag(context)
        val changed = previous != normalized

        runCatching {
            val editor = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
            if (normalized == null) {
                editor.remove(KEY_LANGUAGE_TAG)
            } else {
                editor.putString(KEY_LANGUAGE_TAG, normalized)
            }
            editor.apply()
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            runCatching {
                val localeManager = context.getSystemService(LocaleManager::class.java)
                val targetList = if (normalized == null) {
                    LocaleList.getEmptyLocaleList()
                } else {
                    LocaleList.forLanguageTags(normalized)
                }
                if (localeManager != null && localeManager.applicationLocales != targetList) {
                    localeManager.applicationLocales = targetList
                }
            }
        }

        val localizedContext = wrapContext(context, normalized)
        runCatching {
            PushChannels.ensureChannels(
                context = localizedContext,
                copy = AppPushBridge.buildPushDisplayCopy(localizedContext),
            )
        }
        return changed
    }

    fun wrapContext(base: Context, languageTag: String? = readPersistedLanguageTag(base)): Context {
        val normalized = SupportedAppLanguages.normalize(languageTag) ?: return base
        val locale = Locale.forLanguageTag(normalized)
        val config = Configuration(base.resources.configuration)
        config.setLocales(LocaleList(locale))
        return base.createConfigurationContext(config)
    }
}
