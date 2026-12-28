package dev.noelka.yam;

/** A conservative, bounded peak envelope of a completely decoded stereo tail.
 * No downmix or RMS averaging can hide a transient on either channel. */
public final class PcmQuietOutro {
    private PcmQuietOutro() {}
    public static final int WINDOW_MS = 10000;
    static final int BIN_MS = 100;
    static final int KEEP_MS = 500;
    static final int MIN_QUIET_MS = 1800;

    /** Returns milliseconds to omit, or zero when proof is incomplete. */
    public static int trimMs(short[] stereo, int rate) {
        return trimMs(stereo, rate, false);
    }

    public static int trimMs(short[] stereo, int rate, boolean exactSilenceOnly) {
        if (rate < 8000 || rate > 48000 || stereo == null ||
            stereo.length != rate * 20) return 0;
        int bins = WINDOW_MS / BIN_MS, framesPerBin = rate / 10;
        // Native sample rates supported by the decoder divide by ten.
        if (rate % 10 != 0) return 0;
        int[] peaks = new int[bins];
        int reference = 0;
        for (int i = 0; i < bins; i++) {
            for (int at = i * framesPerBin * 2; at < (i + 1) * framesPerBin * 2; at++)
                peaks[i] = Math.max(peaks[i], Math.abs((int) stereo[at]));
            reference = Math.max(reference, peaks[i]);
        }
        // Peak <= -58 dBFS AND 42 dB below a clearly audible reference.
        // No entirely quiet, very quiet, or impulse-only tail can be trimmed.
        if (reference < 1638) return 0;
        int threshold = exactSilenceOnly ? 0 : Math.min(41, (int) (reference * .007943));
        int last = bins - 1;
        while (last >= 0 && peaks[last] <= threshold) last--;
        int quietMs = (bins - 1 - last) * BIN_MS;
        if (quietMs < MIN_QUIET_MS) return 0;
        int audibleBins = 0;
        for (int i = 0; i <= last; i++)
            if (peaks[i] >= 655) audibleBins++;
        if (audibleBins < 10) return 0;
        // Keep 500ms after the last unsafe bin; quantization can only retain more.
        return Math.max(0, quietMs - KEEP_MS);
    }
}
