package dev.noelka.yam;

import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.os.SystemClock;
import java.io.File;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Decodes only a bounded window of an existing local audio file. The result
 * is interleaved stereo PCM16 at a common sample rate, independently of the
 * source's own sample rate. No network, full-library scan or music rewrite. */
public final class PcmWindowDecoder {
    private PcmWindowDecoder() {}
    public static short[] decode(File file, long startMs, int lengthMs, int outputRate) throws IOException {
        if (!file.isFile() || startMs < 0 || lengthMs <= 0 || lengthMs > 10000 || outputRate < 8000 || outputRate > 48000)
            throw new IllegalArgumentException("Invalid local PCM window");
        final int count = Math.max(2, (int)Math.round(outputRate * lengthMs / 1000.0));
        final short[] result = new short[count*2];
        final long startUs = Math.multiplyExact(startMs, 1000L);
        final long deadline = SystemClock.elapsedRealtime() + 15000;
        MediaExtractor extractor = new MediaExtractor();
        MediaCodec decoder = null;
        try {
            extractor.setDataSource(file.getAbsolutePath());
            MediaFormat track = null;
            for (int i=0;i<extractor.getTrackCount();i++) {
                MediaFormat candidate = extractor.getTrackFormat(i);
                String mime = candidate.getString(MediaFormat.KEY_MIME);
                if (mime != null && mime.startsWith("audio/")) { track = candidate; extractor.selectTrack(i); break; }
            }
            if (track == null) throw new IOException("No audio stream");
            String mime=track.getString(MediaFormat.KEY_MIME);
            decoder = MediaCodec.createDecoderByType(mime);
            decoder.configure(track, null, null, 0);
            decoder.start();
            // MP3 decoders may drop priming frames after a seek. Decode a
            // bounded half-second preroll, instead of skipping real samples.
            extractor.seekTo(Math.max(0L,startUs-500000L), MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
            boolean inputEnded = false;
            int rate = track.getInteger(MediaFormat.KEY_SAMPLE_RATE), channels = track.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
            validateFormat(rate,channels,AudioFormat.ENCODING_PCM_16BIT);
            int written = 0;
            boolean firstBuffer = true;
            long primingUs=0;
            double nextPcmUs=Double.NaN;
            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            while (written < count) {
                if (Thread.currentThread().isInterrupted() || SystemClock.elapsedRealtime() > deadline)
                    throw new IOException("PCM preparation cancelled or timed out");
                if (!inputEnded) {
                    int slot = decoder.dequeueInputBuffer(5000);
                    if (slot >= 0) {
                        ByteBuffer input = decoder.getInputBuffer(slot);
                        if (input == null) throw new IOException("Decoder input unavailable");
                        input.clear();
                        int size = extractor.readSampleData(input, 0);
                        if (size < 0) {
                            decoder.queueInputBuffer(slot,0,0,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                            inputEnded = true;
                        } else {
                            decoder.queueInputBuffer(slot,0,size,extractor.getSampleTime(),0);
                            extractor.advance();
                        }
                    }
                }
                int outputSlot = decoder.dequeueOutputBuffer(info, 5000);
                if (outputSlot == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    MediaFormat format = decoder.getOutputFormat();
                    rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE);
                    channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
                    int encoding = format.containsKey(MediaFormat.KEY_PCM_ENCODING) ? format.getInteger(MediaFormat.KEY_PCM_ENCODING) : AudioFormat.ENCODING_PCM_16BIT;
                    validateFormat(rate,channels,encoding);
                    continue;
                }
                if (outputSlot < 0) continue;
                try {
                    ByteBuffer output = decoder.getOutputBuffer(outputSlot);
                    if (output != null && info.size > 0) {
                        output.order(ByteOrder.LITTLE_ENDIAN);
                        int frames = info.size/(2*channels);
                        long pts = info.presentationTimeUs;
                        // Some MP3 decoders discard encoder priming and emit
                        // their first PCM frame with a positive timestamp
                        // (48 ms on the S9). At logical track start only,
                        // align to the first real decoded sample. Do not mask
                        // later discontinuities or shift arbitrary silence.
                        if (firstBuffer) {
                            firstBuffer = false;
                            if (startMs == 0 && "audio/mpeg".equals(mime) && pts > 0 && pts <= 100000L) primingUs = pts;
                        }
                        // PCM frames are contiguous within a decoder stream;
                        // codec packet timestamps can jitter several ms (MP3
                        // encoder delay / packet boundaries). Keep a continuous
                        // sample clock and reject substantial discontinuities.
                        double pcmStart = Double.isNaN(nextPcmUs) ? pts : nextPcmUs;
                        if (!Double.isNaN(nextPcmUs) && Math.abs(pts-nextPcmUs)>50000.0)
                            throw new IOException("Decoder PCM clock discontinuity");
                        double bufferEnd = pcmStart + frames * 1000000.0 / rate;
                        nextPcmUs = bufferEnd;
                        while (written < count) {
                            double time = startUs + primingUs + written * 1000000.0/outputRate;
                            if (time >= bufferEnd) break;
                            // Normal integer microsecond rounding can produce a
                            // sub-sample gap. A real missing block is a failure.
                            if (time < pcmStart - 2000) throw new IOException("Missing PCM at window start or discontinuity: target="+time+" pts="+pts+" written="+written+" rate="+rate);
                            double source = Math.max(0.0,(time-pcmStart)*rate/1000000.0);
                            int f0 = Math.min(frames-1,(int)Math.floor(source));
                            int f1 = Math.min(frames-1,f0+1);
                            if (f0 < 0) break;
                            double mix = Math.max(0.0,Math.min(1.0,source-f0));
                            for(int ch=0;ch<2;ch++) {
                                int lane = Math.min(ch,channels-1);
                                short a = output.getShort(info.offset+(f0*channels+lane)*2);
                                short b = output.getShort(info.offset+(f1*channels+lane)*2);
                                result[written*2+ch] = (short)Math.round(a+(b-a)*mix);
                            }
                            written++;
                        }
                    }
                } finally { decoder.releaseOutputBuffer(outputSlot,false); }
                if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0 && written < count)
                    throw new IOException("PCM window extends beyond decoded end");
            }
            return result;
        } catch (RuntimeException error) { throw new IOException("PCM window decoding failed",error); }
        finally { if (decoder != null) { try { decoder.stop(); } catch (Exception ignored) {} decoder.release(); } extractor.release(); }
    }
    private static void validateFormat(int rate,int channels,int encoding) throws IOException {
        if(rate < 8000 || rate > 192000 || channels < 1 || channels > 2 || encoding != AudioFormat.ENCODING_PCM_16BIT)
            throw new IOException("Unsupported decoder PCM format");
    }
}
