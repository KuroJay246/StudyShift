package com.dexterous.flutterlocalnotifications;

import com.dexterous.flutterlocalnotifications.models.NotificationDetails;
import java.time.DateTimeException;
import java.time.LocalDateTime;
import java.time.ZoneId;

/** Last check at Android delivery, including when the Flutter process is gone. */
final class ReminderDelivery {
  private ReminderDelivery() {}

  static boolean shouldPost(NotificationDetails details, long now) {
    if (!"schedule_reminders".equals(details.channelId)
        || details.tag == null || !details.tag.startsWith("shift-study-reminder:")
        || details.timeoutAfter == null || details.scheduledDateTime == null
        || details.timeZoneName == null) {
      // Legacy notifications without a known duration keep their original behavior.
      return true;
    }
    try {
      // Resolve the same local trigger and zone used by zonedScheduleNotification.
      long trigger = LocalDateTime.parse(details.scheduledDateTime)
          .atZone(ZoneId.of(details.timeZoneName)).toInstant().toEpochMilli();
      long duration = details.timeoutAfter;
      if (duration <= 0) return false;
      long elapsed = Math.max(0L, Math.subtractExact(now, trigger));
      if (elapsed >= duration) return false;
      // Android counts timeoutAfter from posting, not from the scheduled trigger.
      details.timeoutAfter = duration - elapsed;
      return true;
    } catch (DateTimeException | ArithmeticException invalid) {
      // Never crash broadcast handling on a malformed stored date.
      return false;
    }
  }
}
