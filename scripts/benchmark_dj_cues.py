"""Read-only, aggregate-only diagnostic for an explicitly authorized music root.

Use synthetic fixtures by default in tests. On a user's authorized local PC,
run: python -m scripts.benchmark_dj_cues /authorized/Music --limit 99
An optional caller-supplied ordered JSON array of relative file paths can
represent the user's actual DJ-ranked queue; no filenames are printed.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import subprocess
import time

from apps.server import dj_cues as cues

FORMATS={".wav",".flac",".mp3",".ogg",".opus",".m4a",".aac",".aiff"}


def aggregate(maps):
    pairs=Counter(ordered_possible=len(maps)*(len(maps)-1))
    stage=Counter()
    fixed=Counter()
    nearby=Counter()
    outgoing=set()
    nearby_outgoing=set()
    fixed_outgoing=set()
    for i,source in enumerate(maps):
        if source is None:
            pairs["missing_map"]+=len(maps)-1
            continue
        has_early=False
        for j,sink in enumerate(maps):
            if i==j:
                continue
            if sink is None:
                pairs["missing_map"]+=1
                continue
            pairs["evaluated"]+=1
            if source["exits"]:
                pairs["source_exit"]+=1
            if sink["intros"]:
                pairs["target_intro"]+=1
            if source["exits"] and sink["intros"]:
                pairs["dual_evidence"]+=1
            plan=cues.pair_plan(source,sink)
            stage.update(plan["counts"])
            accepted=bool(plan["candidates"])
            end=bool(plan["end_control"])
            pairs["early"]+=accepted
            pairs["end_control"]+=end
            has_early|=accepted
            if j==i+1:
                fixed["evaluated"]+=1
                fixed["early"]+=accepted
                fixed["end_control"]+=end
                if accepted:
                    fixed_outgoing.add(i)
            if i<j<=i+4:
                nearby["evaluated"]+=1
                nearby["early"]+=accepted
                nearby["end_control"]+=end
                if accepted:
                    nearby_outgoing.add(i)
        if has_early:
            outgoing.add(i)
    return {
        "pairs":dict(pairs),"rejection_candidates":dict(stage),
        "fixed_queue":{"possible":max(0,len(maps)-1),**dict(fixed),"outgoing_coverage":len(fixed_outgoing)},
        "nearby_four":{"possible":sum(min(4,len(maps)-i-1) for i in range(len(maps))),
                       **dict(nearby),"outgoing_coverage":len(nearby_outgoing)},
        "all_pairs_outgoing_coverage":len(outgoing),
        "track_denominator":len(maps),
    }


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root",type=Path)
    parser.add_argument("--limit",type=int,default=99)
    parser.add_argument("--ordered-list",type=Path)
    args=parser.parse_args()
    if not 1<=args.limit<=200:
        parser.error("Limit 1–200")
    root=args.root.resolve(strict=True)
    if not root.is_dir():
        parser.error("Choose an authorized directory")
    if args.ordered_list:
        names=json.loads(args.ordered_list.read_text())
        if not isinstance(names,list) or not all(isinstance(n,str) for n in names):
            parser.error("Choose a local JSON array of paths")
        if len(set(names))!=len(names):
            parser.error("The ordered list must not repeat files")
        paths=[root/name for name in names]
        order="caller-supplied queue; not independently verified as taste-ranked"
    else:
        paths=sorted(p for p in root.rglob("*") if p.is_file() and p.suffix.lower() in FORMATS)
        order="deterministic path order; not taste-ranked"
    paths=paths[:args.limit]
    maps=[]
    report=Counter()
    stages=Counter()
    start=time.monotonic()
    for p in paths:
        report["sampled"]+=1
        try:
            if p.resolve()!=p or not p.is_relative_to(root) or not p.is_file() or p.suffix.lower() not in FORMATS:
                report["unsupported_or_unsafe"]+=1
                maps.append(None)
                continue
            proc=subprocess.run(["ffprobe","-v","error","-protocol_whitelist","file","-show_entries",
                                 "format=duration","-of","default=nw=1:nk=1",str(p)],
                                capture_output=True,text=True,timeout=12,check=True)
            duration=float(proc.stdout)
            if not 8<=duration<=cues.MAX_SECONDS:
                report["duration_outside_bounds"]+=1
                maps.append(None)
                continue
            value=cues.analyze(p)
            maps.append(value)
            report["decoded"]+=1
            report["tracks_with_exit"]+=bool(value["exits"])
            report["tracks_with_intro"]+=bool(value["intros"])
            report["tracks_with_end_control"]+=bool(value["end"])
            stages.update(value["counts"])
        except (OSError,ValueError,subprocess.SubprocessError):
            report["unavailable"]+=1
            maps.append(None)
    print(json.dumps({"order":order,"tracks":dict(report),"cue_stages":dict(stages),
                      "elapsed_seconds":round(time.monotonic()-start,2),**aggregate(maps)},indent=2))


if __name__=="__main__":
    main()
