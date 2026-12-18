package com.yyn123.board

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.provider.CalendarContract
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import android.provider.CalendarContract.Reminders
import org.json.JSONArray
import org.json.JSONObject
import java.util.TimeZone

// “号外提醒”日程。提醒由系统日历自己排程和发通知，
// 所以号外被划掉、被 force-stop 都不影响。
data class CalendarReminderItem(
    val key: String,
    val blockId: String,
    val title: String,
    val text: String,
    val startAt: Long,
    val endAt: Long,
    val leads: List<Int>,
)

data class CalendarSyncPayload(
    val complete: Boolean,
    val items: List<CalendarReminderItem>,
)

object CalendarReminderScheduler {
    const val RESULT_NO_PERMISSION = -1
    const val RESULT_NO_CALENDAR = -2
    const val RESULT_ERROR = -3

    private const val PREFS = "haowai_calendar"
    private const val KEY_MAP = "events_v2"
    private const val KEY_FINGERPRINTS = "fingerprints_v1"

    // 独立本地日历，不挂账号、不同步云端。
    private const val CALENDAR_KEY = "haowai_reminders_v1"
    private const val CALENDAR_NAME = "号外提醒"
    private const val ACCOUNT_NAME = "号外"
    private const val ACCOUNT_TYPE = CalendarContract.ACCOUNT_TYPE_LOCAL

    fun hasPermission(context: Context): Boolean {
        return context.checkSelfPermission(Manifest.permission.READ_CALENDAR) ==
            PackageManager.PERMISSION_GRANTED &&
            context.checkSelfPermission(Manifest.permission.WRITE_CALENDAR) ==
            PackageManager.PERMISSION_GRANTED
    }

    // 返回实际排好的日程数；负数表示失败原因。
    //
    // complete=true 表示 Flutter 给的是完整快照，可以删掉快照里没有的旧日程；
    // complete=false 只能新增/更新，绝不删除。空列表也不等于“清空”。
    @Synchronized
    fun sync(context: Context, rawJson: String): Int {
        if (!hasPermission(context)) return RESULT_NO_PERMISSION
        val payload = parsePayload(rawJson)
        if (payload.items.isEmpty()) {
            if (payload.complete) cleanupWithoutSchedule(context)
            return 0
        }
        val calendarId = ensureCalendar(context) ?: return RESULT_NO_CALENDAR
        val map = loadMap(context).toMutableMap()
        val fingerprints = loadFingerprints(context).toMutableMap()
        val nowMs = System.currentTimeMillis()
        var scheduled = 0

        for (item in payload.items) {
            // 公告开始时间已过，不再保留日程。
            val startMs = item.startAt * 1000L
            if (startMs <= nowMs) {
                map.remove(item.key)?.let { deleteEvent(context, it) }
                fingerprints.remove(item.key)
                continue
            }

            // 提醒点已经过去（比如选“7 天前”但公告 2 天后就开始）：
            // 丢掉这个提醒点；全部都过去时退回开始时提醒。
            val effective = item.leads
                .filter { it >= 0 }
                .map { it to (startMs - it * 60_000L) }
                .filter { it.second > nowMs }
                .map { it.first }
                .distinct()
                .sortedDescending()
            val leads = if (effective.isEmpty()) listOf(0) else effective

            val oldId = map[item.key]
            val fp = fingerprint(item, leads, calendarId)
            // 内容没变：不碰系统日历，避免每次打开都整体重写。
            if (oldId != null && fingerprints[item.key] == fp) {
                scheduled++
                continue
            }

            val eventId = if (oldId != null && updateEvent(context, oldId, item, calendarId)) {
                oldId
            } else {
                oldId?.let { deleteEvent(context, it) }
                createEvent(context, item, calendarId)
            }

            if (eventId != null) {
                map[item.key] = eventId
                if (setReminders(context, eventId, leads)) {
                    scheduled++
                    fingerprints[item.key] = fp
                } else {
                    fingerprints.remove(item.key)
                }
            }
        }

        // 只有完整快照才允许删掉“这次没带上的”日程。
        if (payload.complete) {
            val keepKeys = payload.items.map { it.key }.toSet()
            for (key in map.keys.toList()) {
                if (!keepKeys.contains(key)) {
                    map[key]?.let { deleteEvent(context, it) }
                    map.remove(key)
                    fingerprints.remove(key)
                }
            }
            cleanupOrphans(context, calendarId, keepKeys)
        }
        saveMap(context, map)
        saveFingerprints(context, fingerprints)
        return scheduled
    }

    private fun ensureCalendar(context: Context): Long? {
        findCalendarByName(context)?.let { return it }

        val resolver = context.contentResolver
        val uri = Calendars.CONTENT_URI.buildUpon()
            .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
            .appendQueryParameter(Calendars.ACCOUNT_NAME, ACCOUNT_NAME)
            .appendQueryParameter(Calendars.ACCOUNT_TYPE, ACCOUNT_TYPE)
            .build()
        val values = ContentValues().apply {
            put(Calendars.ACCOUNT_NAME, ACCOUNT_NAME)
            put(Calendars.ACCOUNT_TYPE, ACCOUNT_TYPE)
            put(Calendars.NAME, CALENDAR_KEY)
            put(Calendars.CALENDAR_DISPLAY_NAME, CALENDAR_NAME)
            put(Calendars.CALENDAR_COLOR, 0xFF4A90D9.toInt())
            put(Calendars.CALENDAR_ACCESS_LEVEL, Calendars.CAL_ACCESS_OWNER)
            put(Calendars.OWNER_ACCOUNT, ACCOUNT_NAME)
            put(Calendars.VISIBLE, 1)
            put(Calendars.SYNC_EVENTS, 0)
            put(Calendars.CALENDAR_TIME_ZONE, TimeZone.getDefault().id)
        }
        val created = try {
            resolver.insert(uri, values)
        } catch (_: Exception) {
            null
        }
        created?.lastPathSegment?.toLongOrNull()?.let { return it }

        // 个别 ROM 不允许 App 建本地日历，退回系统里可写的日历。
        return findWritableCalendar(context)
    }

    private fun findCalendarByName(context: Context): Long? {
        val projection = arrayOf(
            Calendars._ID,
            Calendars.CALENDAR_ACCESS_LEVEL,
            Calendars.ACCOUNT_NAME,
            Calendars.ACCOUNT_TYPE,
            Calendars.OWNER_ACCOUNT,
        )
        val selection = "${Calendars.NAME} = ? AND ${Calendars.DELETED} = 0"
        return try {
            context.contentResolver.query(
                Calendars.CONTENT_URI,
                projection,
                selection,
                arrayOf(CALENDAR_KEY),
                null,
            )?.use { cursor ->
                if (!cursor.moveToFirst()) return null
                val id = cursor.getLong(0)
                val access = cursor.getInt(1)
                if (access < Calendars.CAL_ACCESS_CONTRIBUTOR) return null
                val account = cursor.getString(2) ?: ACCOUNT_NAME
                val type = cursor.getString(3) ?: ACCOUNT_TYPE
                val owner = cursor.getString(4) ?: account
                if (account != ACCOUNT_NAME || owner != ACCOUNT_NAME) {
                    migrateAccountName(context, id, account, type)
                }
                id
            }
        } catch (_: Exception) {
            null
        }
    }

    // 1.5.0 的旧日历账户叫 haowai；升到新版本后改成“号外”。
    // 账户列在日历 Provider 里可以更新，不需要删日历重建。
    private fun migrateAccountName(
        context: Context,
        calendarId: Long,
        account: String,
        type: String,
    ) {
        val uri = Calendars.CONTENT_URI.buildUpon()
            .appendPath(calendarId.toString())
            .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
            .appendQueryParameter(Calendars.ACCOUNT_NAME, account)
            .appendQueryParameter(Calendars.ACCOUNT_TYPE, type)
            .build()
        val values = ContentValues().apply {
            put(Calendars.ACCOUNT_NAME, ACCOUNT_NAME)
            put(Calendars.OWNER_ACCOUNT, ACCOUNT_NAME)
        }
        try {
            context.contentResolver.update(uri, values, null, null)
        } catch (_: Exception) {
        }
    }

    private fun findWritableCalendar(context: Context): Long? {
        val projection = arrayOf(
            Calendars._ID,
            Calendars.CALENDAR_ACCESS_LEVEL,
            Calendars.IS_PRIMARY,
        )
        val selection = "${Calendars.CALENDAR_ACCESS_LEVEL} >= ? AND ${Calendars.VISIBLE} = 1"
        val sort = "${Calendars.IS_PRIMARY} DESC, ${Calendars.CALENDAR_ACCESS_LEVEL} DESC"
        return try {
            context.contentResolver.query(
                Calendars.CONTENT_URI,
                projection,
                selection,
                arrayOf(Calendars.CAL_ACCESS_CONTRIBUTOR.toString()),
                sort,
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getLong(0) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun createEvent(
        context: Context,
        item: CalendarReminderItem,
        calendarId: Long,
    ): Long? {
        val values = eventValues(context, item, calendarId)
        return try {
            context.contentResolver.insert(Events.CONTENT_URI, values)
                ?.lastPathSegment
                ?.toLongOrNull()
        } catch (_: Exception) {
            null
        }
    }

    private fun updateEvent(
        context: Context,
        eventId: Long,
        item: CalendarReminderItem,
        calendarId: Long,
    ): Boolean {
        val values = eventValues(context, item, calendarId)
        return try {
            val rows = context.contentResolver.update(
                ContentUris.withAppendedId(Events.CONTENT_URI, eventId),
                values,
                null,
                null,
            )
            rows > 0
        } catch (_: Exception) {
            false
        }
    }

    private fun eventValues(
        context: Context,
        item: CalendarReminderItem,
        calendarId: Long,
    ): ContentValues {
        val startMs = item.startAt * 1000L
        val endMs = maxOf(item.endAt, item.startAt) * 1000L
        return ContentValues().apply {
            put(Events.CALENDAR_ID, calendarId)
            put(Events.TITLE, item.title.ifBlank { "公告" })
            put(Events.DESCRIPTION, item.text)
            put(Events.DTSTART, startMs)
            put(Events.DTEND, endMs)
            put(Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
            put(Events.HAS_ALARM, 1)
            put(Events.AVAILABILITY, Events.AVAILABILITY_FREE)
            put(Events.STATUS, Events.STATUS_CONFIRMED)
            put(Events.CUSTOM_APP_PACKAGE, context.packageName)
            put(Events.CUSTOM_APP_URI, uriFor(item.key))
        }
    }

    private fun setReminders(context: Context, eventId: Long, leads: List<Int>): Boolean {
        val resolver = context.contentResolver
        try {
            resolver.delete(
                Reminders.CONTENT_URI,
                "${Reminders.EVENT_ID} = ?",
                arrayOf(eventId.toString()),
            )
        } catch (_: Exception) {
        }
        var ok = false
        for (lead in leads.distinct().sortedDescending()) {
            if (lead < 0) continue
            val values = ContentValues().apply {
                put(Reminders.EVENT_ID, eventId)
                put(Reminders.MINUTES, lead)
                put(Reminders.METHOD, Reminders.METHOD_ALERT)
            }
            val inserted = try {
                resolver.insert(Reminders.CONTENT_URI, values) != null
            } catch (_: Exception) {
                // 个别日历只接受默认提醒方式。
                try {
                    values.put(Reminders.METHOD, Reminders.METHOD_DEFAULT)
                    resolver.insert(Reminders.CONTENT_URI, values) != null
                } catch (_: Exception) {
                    false
                }
            }
            if (inserted) ok = true
        }
        return ok
    }

    private fun deleteEvent(context: Context, eventId: Long) {
        try {
            context.contentResolver.delete(
                ContentUris.withAppendedId(Events.CONTENT_URI, eventId),
                null,
                null,
            )
        } catch (_: Exception) {
        }
    }

    private fun cleanupWithoutSchedule(context: Context) {
        val calendarId = findCalendarByName(context) ?: findWritableCalendar(context)
        val map = loadMap(context)
        for (id in map.values) deleteEvent(context, id)
        saveMap(context, emptyMap())
        if (calendarId != null) cleanupOrphans(context, calendarId, emptySet())
    }

    // APP 数据被清掉后 map 会丢，这里按包名把本日历里残留的旧事件删掉。
    private fun cleanupOrphans(context: Context, calendarId: Long, keepKeys: Set<String>) {
        val projection = arrayOf(Events._ID, Events.CUSTOM_APP_URI)
        val selection = "${Events.CALENDAR_ID} = ? AND ${Events.CUSTOM_APP_PACKAGE} = ?"
        val keepUris = keepKeys.map { uriFor(it) }.toSet()
        val orphans = mutableListOf<Long>()
        try {
            context.contentResolver.query(
                Events.CONTENT_URI,
                projection,
                selection,
                arrayOf(calendarId.toString(), context.packageName),
                null,
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val uri = cursor.getString(1) ?: continue
                    if (!keepUris.contains(uri)) orphans.add(cursor.getLong(0))
                }
            }
        } catch (_: Exception) {
        }
        for (id in orphans) deleteEvent(context, id)
    }

    private fun uriFor(key: String): String = "haowai://reminder/$key"

    private fun parsePayload(rawJson: String): CalendarSyncPayload {
        return try {
            val text = rawJson.trim()
            if (text.startsWith("[")) {
                // 极老的调用只传数组；按完整快照处理。
                return CalendarSyncPayload(true, parseItems(JSONArray(text)))
            }
            val o = JSONObject(text)
            CalendarSyncPayload(
                complete = o.optBoolean("complete", true),
                items = parseItems(o.optJSONArray("items") ?: JSONArray()),
            )
        } catch (_: Exception) {
            CalendarSyncPayload(false, emptyList())
        }
    }

    private fun parseItems(arr: JSONArray): List<CalendarReminderItem> {
        val out = mutableListOf<CalendarReminderItem>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val key = o.optString("key", "")
            val startAt = o.optLong("start", 0)
            val rawEnd = o.optLong("end", 0)
            val leads = mutableListOf<Int>()
            o.optJSONArray("leads")?.let { array ->
                for (j in 0 until array.length()) {
                    val minutes = array.optInt(j, -1)
                    if (minutes >= 0) leads.add(minutes)
                }
            }
            if (leads.isEmpty()) {
                // 兼容旧格式的单个提前量。
                val minutes = o.optInt("leadMinutes", -1)
                if (minutes >= 0) leads.add(minutes)
            }
            if (key.isEmpty() || startAt <= 0 || leads.isEmpty()) continue
            out.add(
                CalendarReminderItem(
                    key = key,
                    blockId = o.optString("blockId", ""),
                    title = o.optString("title", ""),
                    text = o.optString("text", ""),
                    startAt = startAt,
                    endAt = if (rawEnd <= 0 || rawEnd < startAt) {
                        startAt
                    } else {
                        rawEnd
                    },
                    leads = leads.distinct().sortedDescending(),
                )
            )
        }
        return out
    }

    private fun loadMap(context: Context): Map<String, Long> {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_MAP, null) ?: return emptyMap()
        val out = mutableMapOf<String, Long>()
        try {
            val o = JSONObject(raw)
            val keys = o.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                val id = o.optLong(key, 0)
                if (id > 0) out[key] = id
            }
        } catch (_: Exception) {
            return emptyMap()
        }
        return out
    }

    private fun saveMap(context: Context, map: Map<String, Long>) {
        val o = JSONObject()
        for ((key, id) in map) o.put(key, id)
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putString(KEY_MAP, o.toString()).commit()
    }

    // 每个日程的“内容指纹”：标题、时间、正文、提醒点、日历都没变就不重写。
    private fun fingerprint(
        item: CalendarReminderItem,
        leads: List<Int>,
        calendarId: Long,
    ): String = "$calendarId|${item.startAt}|${item.endAt}|${item.title}|${item.text}|" +
        leads.joinToString(",")

    private fun loadFingerprints(context: Context): Map<String, String> {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_FINGERPRINTS, null) ?: return emptyMap()
        val out = mutableMapOf<String, String>()
        try {
            val o = JSONObject(raw)
            val keys = o.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                val fp = o.optString(key, "")
                if (fp.isNotEmpty()) out[key] = fp
            }
        } catch (_: Exception) {
            return emptyMap()
        }
        return out
    }

    private fun saveFingerprints(context: Context, map: Map<String, String>) {
        val o = JSONObject()
        for ((key, fp) in map) o.put(key, fp)
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putString(KEY_FINGERPRINTS, o.toString()).commit()
    }
}
