package dngsoftware.spoolid;

import java.util.Arrays;

/**
 * Android 17 (Pixel) can report a tag over and over while it stays on the phone. A report of the
 * same UID counts as a repeat until the tag has been quiet for {@link #QUIET_MILLIS}.
 */
final class RepeatFilter {

    static final long QUIET_MILLIS = 3000;

    private byte[] uid;
    private long lastSeen;

    /** Records a report; true if it is the tag already being handled. */
    synchronized boolean isRepeat(byte[] id, long now) {
        boolean repeat = Arrays.equals(uid, id) && now - lastSeen < QUIET_MILLIS;
        uid = id.clone();
        lastSeen = now;
        return repeat;
    }

    /** Tag work can itself trigger a new report, so the quiet period restarts when it ends. */
    synchronized void touch(byte[] id, long now) {
        if (Arrays.equals(uid, id)) lastSeen = now;
    }
}
