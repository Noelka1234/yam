package dev.noelka.yam;

/** Host JVM regression: samples are synthetic impulses/constant test signals. */
public final class PcmQuietOutroCheck {
    static final int RATE=48000;
    static short[] tail(int audibleMs, int tailPeak) {
        short[] pcm=new short[RATE*20];
        for(int i=0;i<pcm.length;i++) pcm[i]=(short)(i < audibleMs*RATE*2/1000 ? 12000 : tailPeak);
        return pcm;
    }
    static void expect(String label, int actual, int expected) {
        if(actual!=expected) throw new AssertionError(label+": "+actual+" != "+expected);
    }
    public static void main(String[] args) {
        expect("long silent tail retains 500ms", PcmQuietOutro.trimMs(tail(3000,0),RATE),6500);
        expect("very quiet stereo tail", PcmQuietOutro.trimMs(tail(5000,20),RATE),4500);
        expect("ordinary audible tail", PcmQuietOutro.trimMs(tail(3000,80),RATE),0);
        expect("brief silence retained", PcmQuietOutro.trimMs(tail(9000,0),RATE),0);
        expect("only silence no reference", PcmQuietOutro.trimMs(tail(0,0),RATE),0);
        expect("one impulse not evidence", PcmQuietOutro.trimMs(tail(100,0),RATE),0);
        expect("truncated decode rejected", PcmQuietOutro.trimMs(new short[100],RATE),0);
        short[] stereo=tail(3000,0);
        stereo[stereo.length-3]=1000; // one late transient, only one channel
        expect("late peak protects real sound", PcmQuietOutro.trimMs(stereo,RATE),0);
        short[] quiet=tail(3000,0);
        for(int i=0;i<3*RATE*2;i++) quiet[i]=2000;
        for(int i=3*RATE*2;i<quiet.length;i++) quiet[i]=20;
        expect("relative threshold protects quiet source", PcmQuietOutro.trimMs(quiet,RATE),0);
        expect("native EQ only exact zeros", PcmQuietOutro.trimMs(tail(5000,20),RATE,true),0);
        expect("native EQ exact zeros retains margin", PcmQuietOutro.trimMs(tail(3000,0),RATE,true),6500);
        System.out.println("Quiet outro: all 11 conservative peak-envelope regressions passed");
    }
}
