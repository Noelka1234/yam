package dev.noelka.yam;
import java.io.File;
import java.io.RandomAccessFile;
/** On-device, synthetic local-file diagnostic runner. */
public final class PcmRenderCheck {
    public static void main(String[] args) throws Exception {
        if (args.length != 3 && args.length != 5) throw new IllegalArgumentException("outgoing incoming target [expectedRate expectedChannels]");
        long start=android.os.SystemClock.elapsedRealtime();
        PcmTransitionRenderer.render(new File(args[0]), 1000, new File(args[1]), 0, 10000, new File(args[2]));
        if (args.length == 5) {
            try (RandomAccessFile wav = new RandomAccessFile(args[2], "r")) {
                wav.seek(22);
                int channels = Short.toUnsignedInt(Short.reverseBytes(wav.readShort()));
                int rate = Integer.reverseBytes(wav.readInt());
                if (rate != Integer.parseInt(args[3]) || channels != Integer.parseInt(args[4]))
                    throw new AssertionError("Unexpected WAV shape: " + rate + "/" + channels);
                if (wav.length() != 44L + rate * 10L * channels * 2L)
                    throw new AssertionError("Incorrect WAV frame count");
            }
        }
        System.out.println("Single mixed PCM WAV generated in " +(android.os.SystemClock.elapsedRealtime()-start)+"ms bytes="+new File(args[2]).length());
    }
}
