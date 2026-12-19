package dngsoftware.spoolid;

import android.nfc.Tag;
import android.nfc.TagLostException;
import android.nfc.tech.MifareClassic;

import java.io.Closeable;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * All MIFARE Classic I/O. Call from one background thread only.
 * <p>
 * Android 17 (seen on Pixel 7-10) can leave the RF session unusable after a failed
 * authentication or block read, even though isConnected() still returns true. Every failure here
 * is therefore followed by a full close/connect before anything else is attempted, and short
 * block responses are treated as failures.
 */
public final class TagIo implements Closeable {

    private static final int ATTEMPTS = 3;
    private static final int RECONNECT_TRIES = 10;

    private final MifareClassic mfc;
    private final byte[] uid;
    private final byte[] derivedKey;

    public TagIo(Tag tag) throws IOException {
        mfc = MifareClassic.get(tag);
        if (mfc == null || mfc.getType() != MifareClassic.TYPE_CLASSIC) {
            throw new UnsupportedTagException();
        }
        uid = tag.getId();
        derivedKey = TagCodec.deriveKey(uid);
        mfc.connect();
    }

    public static final class UnsupportedTagException extends IOException {
    }

    public static final class AuthException extends IOException {
    }

    @Override
    public void close() {
        try {
            mfc.close();
        } catch (Exception ignored) {
        }
    }

    private void reconnect() throws IOException {
        close();
        for (int i = 0; i < RECONNECT_TRIES; i++) {
            try {
                mfc.connect();
            } catch (IOException | IllegalStateException ignored) {
            }
            if (mfc.isConnected()) return;
            sleep();
        }
        throw new TagLostException();
    }

    private static void sleep() throws IOException {
        try {
            Thread.sleep(50);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IOException("Interrupted");
        }
    }

    /**
     * Authenticates with key A, trying each candidate key with retries.
     *
     * @return the key that worked, or null if none did
     */
    private byte[] authenticate(int sector, byte[]... keys) throws IOException {
        for (int attempt = 0; attempt < ATTEMPTS; attempt++) {
            for (byte[] key : keys) {
                try {
                    if (mfc.authenticateSectorWithKeyA(sector, key)) return key;
                } catch (IOException ignored) {
                }
                reconnect();
            }
        }
        return null;
    }

    private byte[] requireAuth(int sector, byte[]... keys) throws IOException {
        byte[] key = authenticate(sector, keys);
        if (key == null) throw new AuthException();
        return key;
    }

    private byte[] readBlock(int sector, int block, byte[] key) throws IOException {
        for (int attempt = 0; attempt < ATTEMPTS; attempt++) {
            try {
                byte[] data = mfc.readBlock(block);
                if (data != null && data.length == TagCodec.BLOCK) return data;
            } catch (IOException ignored) {
            }
            reconnect();
            requireAuth(sector, key);
        }
        throw new IOException("Unable to read block " + block);
    }

    private void writeBlock(int sector, int block, byte[] data, byte[] key) throws IOException {
        for (int attempt = 0; ; attempt++) {
            try {
                mfc.writeBlock(block, data);
                return;
            } catch (IOException e) {
                if (attempt == ATTEMPTS - 1) throw e;
                reconnect();
                requireAuth(sector, key);
            }
        }
    }

    private byte[] readSectorData(int sector, byte[] key) throws IOException {
        byte[] data = new byte[TagCodec.SECTOR_DATA];
        int first = mfc.sectorToBlock(sector);
        for (int i = 0; i < 3; i++) {
            System.arraycopy(readBlock(sector, first + i, key), 0, data, i * TagCodec.BLOCK, TagCodec.BLOCK);
        }
        return data;
    }

    private void writeSectorData(int sector, byte[] data, byte[] key) throws IOException {
        int first = mfc.sectorToBlock(sector);
        for (int i = 0; i < 3; i++) {
            byte[] block = Arrays.copyOfRange(data, i * TagCodec.BLOCK, (i + 1) * TagCodec.BLOCK);
            writeBlock(sector, first + i, block, key);
        }
    }

    /** Replaces both keys in the sector trailer, leaving the access bits as they are. */
    private void setSectorKey(int sector, byte[] oldKey, byte[] newKey) throws IOException {
        int trailer = mfc.sectorToBlock(sector) + mfc.getBlockCountInSector(sector) - 1;
        byte[] data = readBlock(sector, trailer, oldKey);
        System.arraycopy(newKey, 0, data, 0, 6);
        System.arraycopy(newKey, 0, data, 10, 6);
        writeBlock(sector, trailer, data, oldKey);
    }

    /** True if sector 1 is protected with the UID derived key, i.e. the tag has been written. */
    public boolean isEncrypted() throws IOException {
        byte[] key = authenticate(1, derivedKey, MifareClassic.KEY_DEFAULT);
        if (key == null) throw new AuthException();
        return key == derivedKey;
    }

    /** The 96 byte tag contents as text. */
    public String read() throws IOException {
        byte[] key = requireAuth(1, derivedKey, MifareClassic.KEY_DEFAULT);
        byte[] s1 = readSectorData(1, key);
        if (key == derivedKey) s1 = TagCodec.decrypt(s1);
        byte[] s2 = new byte[TagCodec.SECTOR_DATA];
        if (authenticate(2, MifareClassic.KEY_DEFAULT) != null) {
            s2 = readSectorData(2, MifareClassic.KEY_DEFAULT);
        }
        return new String(s1, StandardCharsets.UTF_8) + new String(s2, StandardCharsets.UTF_8);
    }

    /** Writes, locks sector 1 with the UID key and reads the data back to confirm it. */
    public void write(String tagData) throws IOException {
        byte[] payload = TagCodec.toPayload(tagData);
        byte[] s1 = TagCodec.encrypt(Arrays.copyOfRange(payload, 0, TagCodec.SECTOR_DATA));
        byte[] s2 = Arrays.copyOfRange(payload, TagCodec.SECTOR_DATA, TagCodec.PAYLOAD);

        byte[] key = requireAuth(1, derivedKey, MifareClassic.KEY_DEFAULT);
        writeSectorData(1, s1, key);
        if (key != derivedKey) setSectorKey(1, key, derivedKey);

        requireAuth(2, MifareClassic.KEY_DEFAULT);
        writeSectorData(2, s2, MifareClassic.KEY_DEFAULT);
        verify(2, MifareClassic.KEY_DEFAULT, s2);
        verify(1, derivedKey, s1);
    }

    private void verify(int sector, byte[] key, byte[] expected) throws IOException {
        requireAuth(sector, key);
        if (!Arrays.equals(expected, readSectorData(sector, key))) {
            throw new IOException("Verification failed");
        }
    }

    /** Erases the data and restores the default key. */
    public void format() throws IOException {
        byte[] zero = new byte[TagCodec.SECTOR_DATA];
        byte[] key = requireAuth(1, derivedKey, MifareClassic.KEY_DEFAULT);
        writeSectorData(1, zero, key);
        if (key == derivedKey) setSectorKey(1, key, MifareClassic.KEY_DEFAULT);
        requireAuth(2, MifareClassic.KEY_DEFAULT);
        writeSectorData(2, zero, MifareClassic.KEY_DEFAULT);
    }

    public static final class Block {
        public enum Kind {LOCKED, DATA, TRAILER, FAILED}

        public final int number;
        public final Kind kind;
        public final String definition;
        public final byte[] data;

        Block(int number, Kind kind, String definition, byte[] data) {
            this.number = number;
            this.kind = kind;
            this.definition = definition;
            this.data = data;
        }
    }

    public static final class Dump {
        public String typeName;
        public String uidHex;
        public final List<Block> blocks = new ArrayList<>();

        /** The text saved by "Read Tag Memory". */
        public String asText() {
            StringBuilder text = new StringBuilder();
            for (Block b : blocks) {
                text.append("Block: ").append(b.number);
                switch (b.kind) {
                    case LOCKED:
                        text.append(" Locked: ").append(utf8(b.data));
                        break;
                    case DATA:
                        if (b.data[0] == 0x00) {
                            text.append(" Raw Data: ").append(utf8(b.data).replace("\0", "*"));
                        } else {
                            text.append(" Raw Data: ").append(utf8(b.data)).append("\r\n");
                            text.append("Block: ").append(b.number).append(" Cipher Data: ")
                                    .append(utf8(TagCodec.decrypt(b.data)));
                        }
                        break;
                    case TRAILER:
                        text.append(" Internal: ").append(utf8(b.data));
                        break;
                    default:
                        text.append(" Failed: Key Required");
                        break;
                }
                text.append("\r\n");
            }
            return text.toString();
        }

        private static String utf8(byte[] data) {
            return new String(data, StandardCharsets.UTF_8);
        }
    }

    public Dump dump() throws IOException {
        Dump dump = new Dump();
        dump.typeName = "Mifare Classic";
        dump.uidHex = Hex.spaced(uid);
        for (int s = 0; s < mfc.getSectorCount(); s++) {
            byte[] key = s == 1
                    ? authenticate(s, derivedKey, MifareClassic.KEY_DEFAULT)
                    : authenticate(s, MifareClassic.KEY_DEFAULT);
            int first = mfc.sectorToBlock(s);
            if (key == null) {
                dump.blocks.add(new Block(first, Block.Kind.FAILED, "", null));
                continue;
            }
            int count = mfc.getBlockCountInSector(s);
            for (int b = 0; b < count; b++) {
                int number = first + b;
                Block.Kind kind = number == 0 ? Block.Kind.LOCKED
                        : b == count - 1 ? Block.Kind.TRAILER : Block.Kind.DATA;
                String definition = number == 0 ? "MANUFACTURER (UID)"
                        : b == count - 1 ? "Keys A/B + Access Bits" : "USER DATA";
                dump.blocks.add(new Block(number, kind, definition, readBlock(s, number, key)));
            }
        }
        return dump;
    }
}
