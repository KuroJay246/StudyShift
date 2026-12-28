package app.shiftstudy.mobile

// Device wall time can change during travel. Use Android's monotonic timestamp.
internal fun isFreshWeatherFix(fixNanos: Long, nowNanos: Long): Boolean =
    fixNanos > 0 && nowNanos - fixNanos in 0L..60_000_000_000L
