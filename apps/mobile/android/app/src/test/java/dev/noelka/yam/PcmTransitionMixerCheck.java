package dev.noelka.yam;

/** Standalone JDK regression; no Android runtime or licensed music required. */
public final class PcmTransitionMixerCheck {
    private static final int RATE = 48000;
    private static short[] tone(int hz, int frames, int level) {
        short[] pcm = new short[frames*2];
        for (int f=0;f<frames;f++) pcm[2*f]=pcm[2*f+1]=(short)Math.round(level*Math.sin(2*Math.PI*hz*f/RATE));
        return pcm;
    }
    private static void check(boolean ok, String message) { if (!ok) throw new AssertionError(message); }
    private static double magnitude(short[] samples,int start,int frames,int hz) {
        double real=0,imag=0;
        for(int i=0;i<frames;i++) { double angle=2*Math.PI*hz*(start+i)/RATE; real+=samples[2*(start+i)]*Math.cos(angle);imag+=samples[2*(start+i)]*Math.sin(angle); }
        return 2*Math.hypot(real,imag)/frames;
    }
    public static void main(String[] args) {
        int frames=RATE*10, chunk=RATE/10;
        short[] a=tone(430,frames,12000), b=tone(970,frames,12000), out=new short[frames*2];
        PcmTransitionMixer mixer=new PcmTransitionMixer(RATE,10000);
        try { mixer.mix(a,0,null,0,out,0,chunk); throw new AssertionError("Missing input accepted"); }
        catch(IllegalArgumentException expected) { check(mixer.mixedFrames()==0,"Missing input advanced clock"); }
        for(int at=0;at<frames;at+=chunk) check(mixer.mix(a,at,b,at,out,at,chunk)==chunk,"Short block");
        check(mixer.finished() && mixer.mixedFrames()==frames,"Wrong exact length");
        int overlap=0, holes=0;
        for(int at=0;at<frames;at+=chunk) {
            double x=magnitude(out,at,chunk,430)/12000, y=magnitude(out,at,chunk,970)/12000;
            if(x>.1 && y>.1) overlap++;
            if(x<.1 && y<.1) holes++;
        }
        double x=magnitude(out,frames/2-chunk/2,chunk,430)/12000, y=magnitude(out,frames/2-chunk/2,chunk,970)/12000;
        check(overlap>=85 && holes==0,"Output has missing or short overlap");
        check(Math.abs(x-.625)<.015 && Math.abs(y-.625)<.015,"Wrong midpoint balance");
        // Same result for a single render or 100 small blocks.
        short[] direct=new short[frames*2];
        PcmTransitionMixer whole=new PcmTransitionMixer(RATE,10000); whole.mix(a,0,b,0,direct,0,frames);
        check(java.util.Arrays.equals(out,direct),"Chunk-boundary sample drift");
        short[] loud=new short[480*2], limiter=new short[480*2]; java.util.Arrays.fill(loud,Short.MAX_VALUE);
        new PcmTransitionMixer(RATE,10).mix(loud,0,loud,0,limiter,0,480);
        for(short sample:limiter) check(sample>=0,"Clipping wrapped around");
        System.out.printf("PCM output: %.1f seconds both tones, %d silent bins, midpoint %.3f/%.3f; exact frame count, chunk invariance and saturation passed%n",overlap*.1,holes,x,y);
    }
}
