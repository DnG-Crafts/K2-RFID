package dngsoftware.spoolid;

import java.util.Locale;

public final class Hex {

    private Hex() {
    }

    /** "04 AB 12 " - each byte followed by a space. */
    public static String spaced(byte[] data) {
        StringBuilder sb = new StringBuilder();
        for (byte b : data) {
            sb.append(String.format(Locale.US, "%02X ", b));
        }
        return sb.toString();
    }

    public static String rgb(int r, int g, int b) {
        return String.format(Locale.US, "%02X%02X%02X", r, g, b);
    }

    public static boolean isColor(String hex) {
        return hex != null && hex.matches("[0-9a-fA-F]{6}");
    }
}
