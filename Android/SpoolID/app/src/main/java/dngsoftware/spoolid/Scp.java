package dngsoftware.spoolid;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

/** The scp protocol for a single file, over the streams of a remote "scp -f" or "scp -t". */
final class Scp {

    private Scp() {
    }

    static byte[] receive(InputStream in, OutputStream out) throws IOException {
        sendOk(out);
        String header = readLine(in);
        if (!header.startsWith("C")) throw new IOException("scp: " + header);
        long remaining = Long.parseLong(header.split(" ")[1]);
        sendOk(out);
        ByteArrayOutputStream data = new ByteArrayOutputStream();
        byte[] buffer = new byte[8192];
        while (remaining > 0) {
            int n = in.read(buffer, 0, (int) Math.min(buffer.length, remaining));
            if (n < 0) throw new IOException("scp: connection closed early");
            data.write(buffer, 0, n);
            remaining -= n;
        }
        readAck(in);
        sendOk(out);
        return data.toByteArray();
    }

    static void send(InputStream in, OutputStream out, String fileName, byte[] data) throws IOException {
        readAck(in);
        out.write(("C0644 " + data.length + " " + fileName + "\n").getBytes(StandardCharsets.UTF_8));
        out.flush();
        readAck(in);
        out.write(data);
        sendOk(out);
        readAck(in);
    }

    private static void sendOk(OutputStream out) throws IOException {
        out.write(0);
        out.flush();
    }

    private static void readAck(InputStream in) throws IOException {
        int code = in.read();
        if (code != 0) {
            throw new IOException("scp: " + (code < 0 ? "no response" : readLine(in)));
        }
    }

    private static String readLine(InputStream in) throws IOException {
        ByteArrayOutputStream line = new ByteArrayOutputStream();
        int b;
        while ((b = in.read()) != '\n') {
            if (b < 0) throw new IOException("scp: no response");
            line.write(b);
        }
        return new String(line.toByteArray(), StandardCharsets.UTF_8);
    }
}
