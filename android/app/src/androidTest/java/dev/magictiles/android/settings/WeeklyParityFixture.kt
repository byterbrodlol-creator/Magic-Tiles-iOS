package dev.magictiles.android.settings

import android.net.Uri
import android.util.Base64
import kotlinx.coroutines.flow.MutableStateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest
import java.time.LocalDate

/**
 * androidTest-only data adapter. Use SettingsContent / WeeklyReportContent for the real UI.
 * Data is derived from the exact published Swift fixture by fixture_alignment.py.
 *
 * The test may use synthetic JPEGs exported by the native iOS fixture only. It must not
 * manufacture fallback art from the screenshots or override the production output.
 */
internal class WeeklyParityFixture private constructor(
    private val byDate: Map<LocalDate, WeekReport>,
    val cases: Map<String, JSONObject>,
    val profile: JSONObject,
    val art: Map<String, String>,
) {
    val referenceMonday: LocalDate = byDate.keys.last()

    fun reader(): WeeklyReportReader = object : WeeklyReportReader {
        override val version = MutableStateFlow(0)
        override suspend fun page(requested: LocalDate, today: LocalDate): WeekPage {
            val first = byDate.keys.first()
            val chosen = requested.coerceIn(first, referenceMonday)
            return WeekPage(first, report(chosen), report(chosen.minusWeeks(1)))
        }
        override suspend fun report(date: LocalDate): WeekReport =
            byDate[date] ?: WeekBuilder(date).build()
        override val referenceMonday get() = this@WeeklyParityFixture.referenceMonday
        override val artwork get() = this@WeeklyParityFixture.art
    }

    companion object {
        private const val baseline = "e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
        private const val fixtureSha = "14d1274a8f34b31a658640cde839c4031abf6ca63f91e56cec9a54f1cf2bc3c1"

        fun load(input: File, artDirectory: File): WeeklyParityFixture {
            require(input.isFile && input.length() in 1..1_000_000)
            val root = JSONObject(input.readText(Charsets.UTF_8))
            require(root.getString("baseline") == baseline && root.getString("weekly_fixture_sha256") == fixtureSha)
            require(root.getInt("scale") == 3 && root.getString("weekly_locale") == "ru")
            val materialized = linkedMapOf<String, String>()
            val originals = JSONObject(File(artDirectory, "art-digests.json").readText(Charsets.UTF_8))
            val used = hashSetOf<Int>()

            fun array(values: JSONArray) = (0 until values.length()).map(values::getJSONObject)
            fun floats(values: JSONArray) = (0 until values.length()).map(values::getDouble)
            fun ints(values: JSONArray) = (0 until values.length()).map(values::getInt)
            fun artwork(seed: Int): File {
                require(seed in 0..100)
                val file = File(artDirectory, "weekly-art-$seed.jpg")
                require(file.isFile && file.length() in 1..2_000_000)
                val digest = MessageDigest.getInstance("SHA-256").digest(file.readBytes())
                    .joinToString("") { "%02x".format(it) }
                require(originals.getString(file.name) == digest) { "iOS fixture image hash mismatch for seed $seed" }
                return file
            }
            fun ranks(w: JSONObject, field: String): List<TopEntry> = array(w.getJSONArray(field)).map { row ->
                val seed = row.getInt("art_seed")
                val id = "qa-weekly-art-$seed"
                if (used.add(seed)) materialized[coverKey(id)] = Uri.fromFile(artwork(seed)).toString()
                TopEntry(row.getString("id"), row.getString("title"), row.getString("subtitle"),
                    row.getDouble("seconds"), row.getInt("plays"), floats(row.getJSONArray("day_seconds")),
                    id, row.getString("album"), row.getString("year"), row.getInt("unique_tracks"))
            }
            val weeks = array(root.getJSONArray("weekly_weeks")).associate { w ->
                val first = LocalDate.parse(w.getString("first"))
                val hours = w.getJSONArray("grid_seconds")
                val grid = (0 until hours.length()).map { floats(hours.getJSONArray(it)) }
                require(grid.size==7 && grid.all { it.size==24 })
                val plays = ints(w.getJSONArray("day_plays"))
                val tracks = ranks(w,"track")
                val count = w.getInt("plays")
                require(plays.size == 7 && tracks.sumOf { it.plays } == count)
                first to WeekReport(first, grid, plays, count, 0.0, tracks,
                    ranks(w,"artist"), ranks(w,"album"), emptyList())
            }
            require(weeks.size == 5 && weeks.keys.last() == LocalDate.of(2026, 12, 14))
            val cases = array(root.getJSONArray("cases")).associateBy { it.getString("id") }
            require(cases.size == 81)
            val original = root.getJSONObject("weekly_profile")
            val profile = JSONObject().put("id","weekly-fixture")
                .put("nickname", original.getString("name")).put("username",original.getString("user"))
                .put("avatar", "music.note")
                .put("avatarJpeg", Base64.encodeToString(artwork(original.getInt("avatar_seed")).readBytes(),Base64.NO_WRAP))
            return WeeklyParityFixture(weeks, cases, profile, materialized)
        }
    }
}
