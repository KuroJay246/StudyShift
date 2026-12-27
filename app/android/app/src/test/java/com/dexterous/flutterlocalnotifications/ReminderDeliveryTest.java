package com.dexterous.flutterlocalnotifications;

import static org.junit.Assert.*;
import com.dexterous.flutterlocalnotifications.models.NotificationDetails;
import java.time.Instant;
import org.junit.Test;

public class ReminderDeliveryTest {
  private static final long START = Instant.parse("2026-12-27T14:45:00Z").toEpochMilli();

  private NotificationDetails reminder() {
    NotificationDetails n = new NotificationDetails();
    n.channelId = "schedule_reminders";
    n.tag = "shift-study-reminder:synthetic";
    n.scheduledDateTime = "2026-12-27T10:45:00";
    n.timeZoneName = "America/Barbados";
    n.timeoutAfter = 60000L;
    return n;
  }

  @Test public void suppressAtOrAfterEnd() {
    assertFalse(ReminderDelivery.shouldPost(reminder(), START + 60000));
    assertFalse(ReminderDelivery.shouldPost(reminder(), START + 78361));
  }

  @Test public void delayedDeliveryUsesOnlyRemainingTime() {
    NotificationDetails n = reminder();
    assertTrue(ReminderDelivery.shouldPost(n, START + 45000));
    assertEquals(Long.valueOf(15000), n.timeoutAfter);
  }

  @Test public void legacyAndOtherChannelsStayUntouched() {
    NotificationDetails n = reminder();
    n.channelId = "another_channel";
    assertTrue(ReminderDelivery.shouldPost(n, START + 90000));
    assertEquals(Long.valueOf(60000), n.timeoutAfter);
    n = reminder();
    n.timeoutAfter = null;
    assertTrue(ReminderDelivery.shouldPost(n, START + 90000));
    assertNull(n.timeoutAfter);
  }
}
