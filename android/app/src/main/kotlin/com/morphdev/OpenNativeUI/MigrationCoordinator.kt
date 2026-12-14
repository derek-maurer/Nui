package com.morphdev.OpenNativeUI

import android.content.Context
import com.morphdev.OpenNativeUI.core.migration.LegacyImportPlan
import com.morphdev.OpenNativeUI.core.migration.LegacyMigrationImporter
import com.morphdev.OpenNativeUI.core.migration.LegacyMigrationJournal
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.io.File

/** Applies and journals a legacy import without persisting credentials. */
class MigrationCoordinator(context: Context) {
    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences("nui_migration", Context.MODE_PRIVATE)

    fun import(text: String): LegacyImportPlan {
        val importer = LegacyMigrationImporter()
        val envelope = importer.parse(text)
        val journal = LegacyMigrationJournal.fromJson(prefs.getString(KEY_JOURNAL, null))
        val plan = importer.plan(envelope, journal)
        if (plan.accounts.isNotEmpty() || plan.conversations.isNotEmpty()) {
            stage(plan)
        }
        val updated = importer.commit(plan, journal)
        prefs.edit().putString(KEY_JOURNAL, updated.toJson()).apply()
        return plan
    }

    fun summary(plan: LegacyImportPlan): String =
        "Imported ${plan.conversations.size} conversations and ${plan.accounts.size} accounts " +
            "(${plan.skippedConversations} skipped, ${plan.skippedJournalEntries} already " +
            "imported, ${plan.droppedCredentials} credentials removed)."

    fun journal(): LegacyMigrationJournal =
        LegacyMigrationJournal.fromJson(prefs.getString(KEY_JOURNAL, null))

    private fun stage(plan: LegacyImportPlan) {
        val directory = File(appContext.filesDir, "migration").apply { mkdirs() }
        val payload = buildJsonObject {
            put(
                "accounts",
                buildJsonArray { plan.accounts.forEach { add(it.raw) } },
            )
            put(
                "conversations",
                buildJsonArray { plan.conversations.forEach { add(it.raw) } },
            )
        }
        File(directory, "imported.json").writeText(payload.toString())
    }

    private companion object {
        const val KEY_JOURNAL = "journal"
    }
}
