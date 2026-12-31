"""Resolve public aggregate ListenBrainz artist chart to exact Wikidata candidates.

Maintainer-only, one serial WDQS connection; no person-level listening data,
no artist photos, and never a runtime dependency. A resolved QID is still only
a candidate requiring full identity, license and photo review.
"""
import argparse
import json
from collections import defaultdict
from pathlib import Path

from scripts.prepare_artist_portrait_pack import Client, MBID, QID, chunks, digest, write_json

CHART_SOURCE = 'https://api.listenbrainz.org/1/stats/sitewide/artists?range=year&count=1000&offset=0'


def chart_rows(chart):
    p = chart['payload']
    artists = p['artists']
    if (chart['source'] != CHART_SOURCE or p['range'] != 'year' or p['offset'] != 0
            or p['count'] != 1000 or len(artists) != 1000
            or not isinstance(p['from_ts'], int) or not isinstance(p['to_ts'], int)
            or p['from_ts'] >= p['to_ts']):
        raise ValueError('Expected exact public sitewide top-1000 calendar-year response')
    ids = set()
    rows = []
    for i, a in enumerate(artists, 1):
        mbid = a.get('artist_mbid')
        if (not isinstance(a['artist_name'], str) or not a['artist_name'].strip()
                or len(a['artist_name']) > 1024 or not isinstance(a['listen_count'], int)
                or a['listen_count'] < 0 or i > 1 and a['listen_count'] > rows[-1]['listen_count']):
            raise ValueError('Invalid or unordered aggregate artist row')
        if mbid is not None:
            if not isinstance(mbid, str) or not MBID.fullmatch(mbid) or mbid in ids:
                raise ValueError('Invalid or duplicate MusicBrainz artist identity')
            ids.add(mbid)
        rows.append({'chart_rank': i, 'artist': a['artist_name'], 'musicbrainz': mbid, 'listen_count': a['listen_count']})
    return rows


def resolve_batch(client, rows):
    mbids = {r['musicbrainz'] for r in rows if r['musicbrainz']}
    if len(rows) > 20 or any(not MBID.fullmatch(mbid) for mbid in mbids):
        raise ValueError('At most twenty exact artist IDs per Wikidata request')
    query = ('SELECT DISTINCT ?artist ?mbid WHERE { VALUES ?mbid { '
             + ' '.join(json.dumps(mbid) for mbid in sorted(mbids))
             + ' } ?artist wdt:P434 ?mbid . }')
    linked = defaultdict(set)
    if mbids:
        for entry in client.sparql(query):
            mbid = entry['mbid']['value']
            uri = entry['artist']['value']
            qid = uri.rsplit('/',1)[-1]
            if mbid not in mbids or not QID.fullmatch(qid) or uri != 'http://www.wikidata.org/entity/' + qid:
                raise ValueError('Unexpected exact Wikidata relation result')
            linked[mbid].add(qid)
    out = []
    for row in rows:
        qids = sorted(linked[row['musicbrainz']])
        out.append({**row, 'wikidata_candidates':qids,
                    'wikidata':qids[0] if len(qids)==1 else None})
    return out


def resolve_chart(client, chart, output, first, last):
    rows = chart_rows(chart)
    checksum = digest(chart)
    previous = json.loads(output.read_text()) if output.exists() else {'chart_sha256':checksum,'rows':[]}
    if previous['chart_sha256'] != checksum:
        raise ValueError('Output belongs to a different source snapshot')
    cached = {r['chart_rank']: r for r in previous['rows']}
    for batch in chunks([r for r in rows[first-1:last] if r['chart_rank'] not in cached],20):
        for r in resolve_batch(client,batch):
            cached[r['chart_rank']] = r
        write_json(output, {'chart_sha256':checksum,'rows':[cached[k] for k in sorted(cached)]})
        print(f'Resolved {len(cached)} chart rows; exact unique QIDs {sum(bool(r["wikidata"]) for r in cached.values())}',flush=True)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('chart',type=Path); p.add_argument('output',type=Path)
    p.add_argument('--contact',required=True); p.add_argument('--delay',type=float,default=1.2)
    p.add_argument('--first',type=int,default=1); p.add_argument('--last',type=int,default=1000)
    a=p.parse_args()
    if not 1<=a.first<=a.last<=1000:p.error('Chart range must be within 1–1000')
    resolve_chart(Client(a.contact,a.delay),json.loads(a.chart.read_text()),a.output,a.first,a.last)


if __name__=='__main__':main()
