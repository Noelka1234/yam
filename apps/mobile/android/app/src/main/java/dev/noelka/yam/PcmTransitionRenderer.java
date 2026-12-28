package dev.noelka.yam;

import android.media.MediaExtractor;
import android.media.MediaFormat;
import java.io.BufferedOutputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;

/** Stages a single, finite WAV containing actual mixed samples of two local
 * decoded windows. Never replaces existing source or caller-owned files. */
public final class PcmTransitionRenderer {
    private PcmTransitionRenderer() {}
    /** Match the successor's native PCM shape so the AudioSink can retain
     * its AudioTrack at the WAV-to-original boundary instead of draining and
     * recreating a different sample-rate output. Unsupported sources fall back. */
    private static int[] successorShape(File incoming) throws IOException {
        MediaExtractor extractor = new MediaExtractor();
        try {
            extractor.setDataSource(incoming.getAbsolutePath());
            for (int i=0; i<extractor.getTrackCount(); i++) {
                MediaFormat format = extractor.getTrackFormat(i);
                String mime = format.getString(MediaFormat.KEY_MIME);
                if (mime == null || !mime.startsWith("audio/")) continue;
                int rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE);
                int channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
                if (rate < 8000 || rate > 48000 || channels < 1 || channels > 2)
                    throw new IOException("Unsupported successor PCM shape");
                return new int[]{rate, channels};
            }
            throw new IOException("No successor audio stream");
        } finally { extractor.release(); }
    }
    /** Only an opt-in Auto + Gapless join inspects the verified local tail.
     * Any uncertain duration, unsupported decode, or quiet-only tail retains EOF. */
    public static int quietOutroTrim(File outgoing, long expectedDurationMs, boolean exactSilenceOnly) {
        if (expectedDurationMs < PcmQuietOutro.WINDOW_MS + 2000) return 0;
        MediaExtractor extractor = new MediaExtractor();
        try {
            extractor.setDataSource(outgoing.getAbsolutePath());
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                MediaFormat format = extractor.getTrackFormat(i);
                String mime = format.getString(MediaFormat.KEY_MIME);
                if (mime == null || !mime.startsWith("audio/")) continue;
                if (!format.containsKey(MediaFormat.KEY_DURATION)) return 0;
                long durationMs = format.getLong(MediaFormat.KEY_DURATION) / 1000;
                // The logical player clock must agree with the decoded source end.
                if (Math.abs(durationMs - expectedDurationMs) > 80) return 0;
                int rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE);
                if (rate < 8000 || rate > 48000 || format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) > 2) return 0;
                short[] pcm = PcmWindowDecoder.decode(outgoing,
                    durationMs - PcmQuietOutro.WINDOW_MS, PcmQuietOutro.WINDOW_MS, rate);
                int trim = PcmQuietOutro.trimMs(pcm, rate, exactSilenceOnly);
                // Inspect the entire actual source tail, including any final
                // milliseconds beyond the logical player clock. Translate the
                // proven end to that clock; this never adds an unproven cut.
                if (trim == 0) return 0;
                return (int)Math.max(0, trim + expectedDurationMs - durationMs);
            }
        } catch (Exception ignored) { /* Uncertain tail is not a cut. */ }
        finally { extractor.release(); }
        return 0;
    }
    public static void render(File outgoing,long outgoingStart,File incoming,long incomingStart,int overlapMs,File target) throws IOException {
        if (target.exists()) throw new IOException("Transition target already exists");
        int[] shape = successorShape(incoming);
        int rate = shape[0], channels = shape[1], bytesPerFrame = channels * 2;
        short[] a=PcmWindowDecoder.decode(outgoing,outgoingStart,overlapMs,rate);
        short[] b=PcmWindowDecoder.decode(incoming,incomingStart,overlapMs,rate);
        PcmTransitionMixer mixer=new PcmTransitionMixer(rate,overlapMs);
        File staged=File.createTempFile("yam-pcm-", ".wav", target.getAbsoluteFile().getParentFile());
        boolean published = false;
        try {
            try(DataOutputStream out=new DataOutputStream(new BufferedOutputStream(new FileOutputStream(staged)))) {
                int dataBytes=Math.toIntExact(mixer.totalFrames()*bytesPerFrame);
                ascii(out,"RIFF"); le32(out,36+dataBytes); ascii(out,"WAVEfmt "); le32(out,16); le16(out,1); le16(out,channels);
                le32(out,rate); le32(out,rate*bytesPerFrame); le16(out,bytesPerFrame); le16(out,16); ascii(out,"data"); le32(out,dataBytes);
                short[] block=new short[4096*2];
                for(int at=0; at<mixer.totalFrames();) {
                    if(Thread.currentThread().isInterrupted()) throw new IOException("Transition render cancelled");
                    int frames=mixer.mix(a,at,b,at,block,0,4096);
                    if (channels == 2) {
                        for(int i=0;i<frames*2;i++) le16(out,block[i]);
                    } else {
                        for(int i=0;i<frames;i++) le16(out,(block[i*2]+block[i*2+1])/2);
                    }
                    at+=frames;
                }
            }
            // Reserve the destination exclusively; a competing caller cannot
            // have its file replaced. The caller only receives it after success.
            if (!target.createNewFile()) throw new IOException("Transition target already exists");
            if (!staged.renameTo(target)) {
                target.delete();
                throw new IOException("Could not publish mixed transition");
            }
            published=true;
        } finally { if(!published) staged.delete(); }
    }
    private static void ascii(DataOutputStream out,String value)throws IOException {out.writeBytes(value);}
    private static void le16(DataOutputStream out,int v)throws IOException {out.writeByte(v);out.writeByte(v>>8);}
    private static void le32(DataOutputStream out,int v)throws IOException {out.writeByte(v);out.writeByte(v>>8);out.writeByte(v>>16);out.writeByte(v>>24);}
}
