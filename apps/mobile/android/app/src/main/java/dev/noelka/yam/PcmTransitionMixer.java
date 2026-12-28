package dev.noelka.yam;

/**
 * Sample-domain equal-power transition mixer. This is deliberately independent
 * of Android playback clocks: the two decoded sources must supply the same
 * sample rate and stereo frames. The consumer receives ONE PCM16 output.
 * No source is advanced when a complete input block is unavailable.
 */
public final class PcmTransitionMixer {
    private final long totalFrames;
    private long mixedFrames;
    private static final double MAX_GAIN_SUM = 1.25;

    public PcmTransitionMixer(int sampleRate, long overlapMillis) {
        if (sampleRate < 8000 || sampleRate > 192000 || overlapMillis <= 0 || overlapMillis > 10000)
            throw new IllegalArgumentException("Unsupported overlap or sample rate");
        totalFrames = Math.max(2, Math.round(sampleRate * overlapMillis / 1000.0));
    }

    public long totalFrames() { return totalFrames; }
    public long mixedFrames() { return mixedFrames; }
    public long remainingFrames() { return totalFrames - mixedFrames; }
    public boolean finished() { return mixedFrames == totalFrames; }

    /**
     * Render exactly frames of stereo PCM, without allocation. Input and output
     * offsets are in frames, not samples. A caller must buffer both sources;
     * absent PCM is a buffering condition, never a successful silent blend.
     * Returns the number of frames actually rendered (clamped at EOF).
     */
    public int mix(short[] outgoing, int outgoingOffset, short[] incoming, int incomingOffset,
                   short[] destination, int destinationOffset, int frames) {
        if (frames < 0 || outgoingOffset < 0 || incomingOffset < 0 || destinationOffset < 0)
            throw new IllegalArgumentException("Negative buffer index");
        int count = (int)Math.min(frames, remainingFrames());
        require(outgoing, outgoingOffset, count);
        require(incoming, incomingOffset, count);
        require(destination, destinationOffset, count);
        for (int i = 0; i < count; i++) {
            double fraction = (double)(mixedFrames + i) / (totalFrames - 1);
            double out = Math.cos(fraction * Math.PI / 2.0);
            double in = Math.sin(fraction * Math.PI / 2.0);
            double norm = Math.max(1.0, (out + in) / MAX_GAIN_SUM);
            out /= norm; in /= norm;
            int a = (outgoingOffset+i)*2, b = (incomingOffset+i)*2, d = (destinationOffset+i)*2;
            destination[d] = clip(outgoing[a] * out + incoming[b] * in);
            destination[d+1] = clip(outgoing[a+1] * out + incoming[b+1] * in);
        }
        mixedFrames += count;
        return count;
    }
    private static void require(short[] samples, int offset, int frames) {
        if (samples == null || ((long) offset + frames) * 2 > samples.length)
            throw new IllegalArgumentException("Incomplete stereo PCM block");
    }
    private static short clip(double sample) {
        return (short)Math.max(Short.MIN_VALUE, Math.min(Short.MAX_VALUE, Math.round(sample)));
    }
}
