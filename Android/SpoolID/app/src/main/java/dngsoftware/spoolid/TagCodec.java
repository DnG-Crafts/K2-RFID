package dngsoftware.spoolid;

import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.util.Arrays;
import java.util.Locale;

import javax.crypto.Cipher;
import javax.crypto.spec.SecretKeySpec;

/**
 * The CFS tag format. Pure Java (no Android classes) so it can be unit tested.
 * <p>
 * Sector 1 (blocks 4-6) holds the first 48 bytes, AES encrypted and protected by a key derived
 * from the tag UID. Sector 2 (blocks 8-10) holds the next 48 bytes (printer type) in plain text.
 */
public final class TagCodec {

    public static final int BLOCK = 16;
    public static final int SECTOR_DATA = 48;
    public static final int PAYLOAD = 96;

    private static final byte[] UID_KEY = "q3bu^t1nqfZ(pf$1".getBytes(StandardCharsets.US_ASCII);
    private static final byte[] DATA_KEY = "H@CFkRnz@KAtBJp2".getBytes(StandardCharsets.US_ASCII);

    private TagCodec() {
    }

    /** The MIFARE key A/B used for sector 1 of the tag with this 4 byte UID. */
    public static byte[] deriveKey(byte[] uid) {
        byte[] block = new byte[BLOCK];
        for (int i = 0; i < BLOCK; i++) {
            block[i] = uid[i % 4];
        }
        return Arrays.copyOf(aes(Cipher.ENCRYPT_MODE, UID_KEY, block), 6);
    }

    public static byte[] encrypt(byte[] data) {
        return aes(Cipher.ENCRYPT_MODE, DATA_KEY, data);
    }

    public static byte[] decrypt(byte[] data) {
        return aes(Cipher.DECRYPT_MODE, DATA_KEY, data);
    }

    private static byte[] aes(int mode, byte[] key, byte[] data) {
        try {
            Cipher cipher = Cipher.getInstance("AES/ECB/NoPadding");
            cipher.init(mode, new SecretKeySpec(key, "AES"));
            return cipher.doFinal(data);
        } catch (GeneralSecurityException e) {
            // Never fall back to writing unencrypted data to a tag.
            throw new IllegalStateException(e);
        }
    }

    /** Pads with spaces (or truncates) to the 96 bytes stored on the tag. */
    public static byte[] toPayload(String tagData) {
        byte[] out = new byte[PAYLOAD];
        Arrays.fill(out, (byte) ' ');
        byte[] src = tagData.getBytes(StandardCharsets.UTF_8);
        System.arraycopy(src, 0, out, 0, Math.min(src.length, PAYLOAD));
        return out;
    }

    public static String build(String materialId, String color, String length, int serial, String printerType) {
        return "AB124"                 // date: month, day, year
                + "0276"               // vendor (Creality)
                + "A2"                 // batch
                + "1" + materialId
                + "0" + color
                + length
                + String.format(Locale.US, "%06d", Math.floorMod(serial, 1000000))
                + "00000000000000"     // reserve
                + printerType;
    }

    public static String materialId(String tag) {
        return tag.substring(12, 17);
    }

    public static String color(String tag) {
        return tag.substring(18, 24);
    }

    public static String length(String tag) {
        return tag.substring(24, 28);
    }

    public static String printerType(String tag) {
        return tag.length() > SECTOR_DATA ? tag.substring(SECTOR_DATA).trim() : "";
    }
}
