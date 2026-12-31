"""Maintainer-only Wikimedia portrait acquisition, review and pack preparation.

Never imported by the player. All discovery and image acquisition is explicit,
serial, rate-limited and cached. Candidates are NOT licensed/reviewed products:
only a separate, image- and metadata-hash-bound review can publish a local pack.
"""

import argparse
import datetime as dt
import hashlib
import json
import re
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from collections import Counter, defaultdict
from html.parser import HTMLParser
from pathlib import Path

from apps.server.albums import key
from apps.server.portrait_pack import LICENSES, verify, verify_bundle

QID = re.compile(r'Q[1-9][0-9]*\Z')
MBID = re.compile(r'[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\Z')
# Direct, verified Wikidata classes: singer, musician, rapper, singer-songwriter,
# composer, pianist, disc jockey, guitarist, record producer and conductor.
# Direct P31 musical group; deliberately not an exact streaming popularity chart.
OCCUPATIONS = ('Q177220', 'Q639669', 'Q2252262', 'Q488205', 'Q36834', 'Q486748',
               'Q130857', 'Q855091', 'Q183945', 'Q158852')
RANK_QUERY = '''SELECT DISTINCT ?artist ?sitelinks WHERE {
 { VALUES ?occupation { %s } ?artist wdt:P106 ?occupation . }
 UNION { ?artist wdt:P31 wd:Q215380 . }
 ?artist wdt:P434 [] ; wikibase:sitelinks ?sitelinks .
 FILTER(?sitelinks >= 35)
} ORDER BY DESC(?sitelinks) ?artist LIMIT %d'''
RANK_SOURCE = ('Wikidata Query Service sitelink count (Wikimedia cross-language '
               'notability proxy, not Spotify or listener ranking); direct known '
               'music occupations or musical group and MusicBrainz artist ID.')
# A second, more targeted roster excludes people lacking known recording-platform
# identity or an image. This is still a notability proxy, not Spotify listening data.
RECORDING_RANK_QUERY = '''SELECT DISTINCT ?artist ?sitelinks WHERE {
 { VALUES ?occupation { %s } ?artist wdt:P106 ?occupation . }
 UNION { ?artist wdt:P31 wd:Q215380 . }
 ?artist wdt:P434 [] ; wdt:P18 [] ; wdt:P1902 [] ; wikibase:sitelinks ?sitelinks .
 FILTER(?sitelinks >= 10)
} ORDER BY DESC(?sitelinks) ?artist LIMIT %d'''
RECORDING_RANK_SOURCE = ('Wikidata Query Service sitelink ranking: direct musical occupations/groups, '
                         'MusicBrainz artist ID, Commons image and Spotify artist ID present '
                         '(identity only, no Spotify streaming statistics). Not listener popularity.')
MAX_CANDIDATES = 3000
COMMONS = 'https://commons.wikimedia.org'
WDQS = 'https://query.wikidata.org/sparql'
IMAGE_HOSTS = ('thumb.wikimedia.org', 'upload.wikimedia.org')
MAX_METADATA = 8 * 1024 * 1024
MAX_SOURCE_IMAGE = 8 * 1024 * 1024
RISKY_PROVENANCE = ('deletion request', 'copyright violation', 'no permission',
                    'license review needed', 'needing license review', 'license review required',
                    'licence review needed', 'needing licence review', 'disputed copyright',
                    'no source', 'unreviewed')
METADATA_FIELDS = ('ObjectName', 'ImageDescription', 'Artist', 'Attribution', 'Credit',
                   'LicenseShortName', 'LicenseUrl', 'Copyrighted', 'Restrictions',
                   'AttributionRequired', 'UsageTerms', 'Categories', 'Permission', 'DeletionReason')


def clean_json(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2) + '\n'


def sha(data):
    return hashlib.sha256(data).hexdigest()


def digest(value):
    return sha(clean_json(value).encode('utf-8'))


def write_json(path, value):
    temp = path.with_suffix(path.suffix + '.tmp')
    temp.write_text(clean_json(value), encoding='utf-8')
    temp.replace(path)


class Plain(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts = []

    def handle_data(self, data):
        self.parts.append(data)


def plain(value):
    parser = Plain()
    parser.feed(str(value or ''))
    return ' '.join(' '.join(parser.parts).split())


def source_title(value):
    parsed = urllib.parse.urlparse(value)
    if parsed.scheme not in ('http', 'https') or parsed.netloc != 'commons.wikimedia.org' or not parsed.path.startswith('/wiki/Special:FilePath/'):
        return None
    title = urllib.parse.unquote(parsed.path.removeprefix('/wiki/Special:FilePath/')).replace('_', ' ')
    if not title or any(c in title for c in ('|', '\n', '\r')) or not title.lower().endswith(('.jpg', '.jpeg', '.png', '.webp')):
        return None
    return 'File:' + title


def valid_source_url(url, hosts):
    p = urllib.parse.urlparse(url)
    return p.scheme == 'https' and p.netloc in hosts and not p.fragment


class NoUnexpectedRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        hosts = ('commons.wikimedia.org', 'query.wikidata.org') + IMAGE_HOSTS
        if not valid_source_url(newurl, hosts):
            raise ValueError('Unexpected Wikimedia redirect target')
        return super().redirect_request(req, fp, code, msg, headers, newurl)


class Client:
    def __init__(self, contact, wait=1.0):
        if not contact or not (contact.startswith('https://') or '@' in contact):
            raise ValueError('Provide a project URL or real contact address (Wikimedia API etiquette)')
        if wait < 1:
            raise ValueError('At least one second between requests is required')
        self.agent = f'YamPortraitPack/0.1 ({contact}; offline pack preparation)'
        self.wait, self.last = wait, 0.0
        self.opener = urllib.request.build_opener(NoUnexpectedRedirect())

    def request(self, url, params=None, *, limit=MAX_METADATA, accept='application/json'):
        hosts = ('commons.wikimedia.org', 'query.wikidata.org') + IMAGE_HOSTS
        if not valid_source_url(url, hosts):
            raise ValueError('Unexpected Wikimedia host')
        if params:
            url += '?' + urllib.parse.urlencode(params)
        for attempt in range(3):
            time.sleep(max(0, self.wait - (time.monotonic() - self.last)))
            self.last = time.monotonic()
            try:
                request = urllib.request.Request(url, headers={'User-Agent': self.agent, 'Accept': accept})
                with self.opener.open(request, timeout=75 if accept.startswith('application/sparql') else 35) as response:
                    if not valid_source_url(response.geturl(), hosts):
                        raise ValueError('Unexpected Wikimedia response host')
                    data = response.read(limit + 1)
                    if len(data) > limit:
                        raise ValueError('Wikimedia response exceeded size limit')
                    return data
            except urllib.error.HTTPError as error:
                if error.code not in (429, 503) or attempt == 2:
                    raise
                delay = error.headers.get('Retry-After', '15')
                # Stop instead of hammering a service requiring a long pause.
                if not delay.isdigit() or int(delay) > 120:
                    raise RuntimeError(f'Wikimedia requested Retry-After: {delay}') from error
                time.sleep(max(15, int(delay)))
        raise RuntimeError('Wikimedia request failed')

    def sparql(self, query):
        result = json.loads(self.request(WDQS, {'query': query, 'format': 'json'}, accept='application/sparql-results+json'))
        return result['results']['bindings']

    def commons(self, titles, thumb_width=500):
        if len(titles) > 20 or type(thumb_width) is not int or not 500 <= thumb_width <= 1200:
            raise ValueError('Maximum twenty Commons identities and 500–1200px thumbnail width per request')
        params = {'action': 'query', 'titles': '|'.join(titles), 'prop': 'imageinfo',
                  'iiprop': 'url|mime|size|extmetadata|sha1|timestamp', 'iiurlwidth': thumb_width,
                  'iiextmetadatafilter': '|'.join(METADATA_FIELDS), 'iilimit': 1,
                  'format': 'json', 'formatversion': 2, 'maxlag': 5}
        for attempt in range(3):
            result = json.loads(self.request(COMMONS + '/w/api.php', params))
            if 'error' not in result:
                return result['query']['pages']
            error = result['error']
            if error.get('code') not in ('maxlag', 'ratelimited') or attempt == 2:
                raise RuntimeError(f'Commons API: {error.get("code")}')
            time.sleep(20 * (attempt + 1))
        raise RuntimeError('Commons requests deferred')


def rank_rows(bindings):
    rows = []
    seen = set()
    for entry in bindings:
        qid = entry['artist']['value'].rsplit('/', 1)[-1]
        if not QID.fullmatch(qid) or qid in seen:
            raise ValueError('Unexpected or duplicate ranking identity')
        seen.add(qid)
        rows.append({'rank': len(rows) + 1, 'wikidata': qid, 'sitelinks': int(entry['sitelinks']['value'])})
    if len(rows) > MAX_CANDIDATES or not rows:
        raise ValueError('Ranking must contain 1–3000 identities')
    return rows


def rank(client, work, count, recording_artists=False):
    query = (RECORDING_RANK_QUERY if recording_artists else RANK_QUERY) % (' '.join('wd:' + qid for qid in OCCUPATIONS), count)
    rows = rank_rows(client.sparql(query))
    work.mkdir(parents=True, exist_ok=True)
    write_json(work / 'ranking.json', {'source': RECORDING_RANK_SOURCE if recording_artists else RANK_SOURCE, 'as_of': dt.date.today().isoformat(),
                                      'query': query, 'entries': rows})
    print(f'{len(rows)} ranked candidates, not verified portraits')


def resolve(client, rows, alternate_map=None, identity_map=None):
    query = ('SELECT ?artist ?artistLabel ?pageTitle ?huTitle ?mbid ?file WHERE { VALUES ?artist { '
             + ' '.join('wd:' + row['wikidata'] for row in rows) + ' } '
               'OPTIONAL { ?artist wdt:P434 ?mbid } OPTIONAL { ?artist wdt:P18 ?file } '
               'OPTIONAL { ?article schema:about ?artist ; schema:isPartOf <https://en.wikipedia.org/> ; schema:name ?pageTitle . } '
               'OPTIONAL { ?huArticle schema:about ?artist ; schema:isPartOf <https://hu.wikipedia.org/> ; schema:name ?huTitle . } '
               'SERVICE wikibase:label { bd:serviceParam wikibase:language "en". } }')
    grouped = defaultdict(list)
    for row in client.sparql(query):
        grouped[row['artist']['value'].rsplit('/', 1)[-1]].append(row)
    resolved = []
    for row in rows:
        found = grouped.get(row['wikidata'], [])
        mbids = {r.get('mbid', {}).get('value', '') for r in found} - {''}
        labels = {r.get('artistLabel', {}).get('value', '') for r in found} - {''}
        labels = {label for label in labels if not QID.fullmatch(label)}
        if not labels:
            # Some valid MusicBrainz-linked entries lack a direct English
            # Wikidata label. The exact linked English Wikipedia title is an
            # identity hint, not a fuzzy lookup; it must still be reviewed.
            labels = {r.get('pageTitle', {}).get('value', '') for r in found} - {''}
            if not labels:
                # Preserve an exact Hungarian article title for regional artists
                # when no English label/article exists. Never transliterate.
                labels = {r.get('huTitle', {}).get('value', '') for r in found} - {''}
        files = {source_title(r.get('file', {}).get('value', '')) for r in found} - {None}
        # Explicit alternative titles are proposed by a maintainer against an
        # exact QID and still require source, license and visual review.
        if alternate_map and row['wikidata'] in alternate_map:
            files = {alternate_map[row['wikidata']]}
        mbid_evidence = {}
        # Some actual performers have distinct MusicBrainz IDs for different
        # stage names. A human may select an exact linked MBID for the intended
        # name, never invent a UUID or bypass a mismatch/ambiguous photo/name.
        if identity_map and row['wikidata'] in identity_map:
            choice = identity_map[row['wikidata']]
            selected = choice['musicbrainz']
            if selected in mbids and len(labels) == 1 and key(choice['artist']) == key(next(iter(labels))):
                mbid_evidence = {'musicbrainz_identity_review': choice, 'linked_musicbrainz_ids': sorted(mbids)}
                mbids = {selected}
            else:
                resolved.append(({**row}, 'Explicit identity no longer matches linked artist'))
                continue
        if len(mbids) != 1 or len(labels) != 1 or len(files) != 1:
            resolved.append(({**row}, 'Identity/image missing or ambiguous in Wikidata'))
            continue
        mbid, label, file = next(iter(mbids)), next(iter(labels)), next(iter(files))
        if not MBID.fullmatch(mbid) or not key(label) or QID.fullmatch(label):
            resolved.append(({**row}, 'Missing confirmed artist label or valid MusicBrainz ID'))
            continue
        resolved.append(({**row, **mbid_evidence, 'artist': label, 'musicbrainz': mbid, 'commons_title': file}, None))
    return resolved


def license_matches(name, url):
    # Commons may emit a localized deed URL instead of the canonical form;
    # both identify the same exact license, never a different version or host.
    canonical = LICENSES.get(name)
    if not canonical:
        return False
    if url.startswith('http://'):
        url = 'https://' + url[7:]
    if url.rstrip('/') + '/' == canonical:
        return True
    return url.startswith(canonical) and bool(re.fullmatch(r'(?:deed(?:\.[a-zA-Z0-9-]+)?|legalcode(?:\.[a-zA-Z0-9-]+)?)/?', url[len(canonical):]))


def wider_thumbnail_if_needed(page):
    """One bounded larger thumbnail for a genuinely wide, high-res source.

    A 500px-wide panorama may be too short to assess an entire band. Avoid
    requesting originals or broad higher resolution: use at most one exact
    thumbnail request up to 1200px wide, only when source height allows it.
    """
    infos = page.get('imageinfo', [])
    if len(infos)!=1:
        return None
    info=infos[0]
    dimensions=[info.get(k) for k in ('width','height','thumbwidth','thumbheight')]
    if any(type(n) is not int or n<=0 for n in dimensions):
        return None
    original_w, original_h, tw, th=dimensions
    if min(tw,th)>=256 or min(original_w,original_h)<256 or original_w<=original_h:
        return None
    required=(320*original_w+original_h-1)//original_h
    proposed=min(required,1200,original_w)
    if proposed<=500 or proposed*original_h//original_w<256:
        return None
    return proposed


def candidate_metadata(row, page):
    if page.get('missing') or page.get('ns') != 6 or page.get('imagerepository') != 'local' or page.get('title') != row.get('commons_title'):
        raise ValueError('Missing, ambiguous, redirected, or non-Commons image')
    infos = page.get('imageinfo', [])
    if len(infos) != 1:
        raise ValueError('No unique latest Commons image information')
    info = infos[0]
    if info.get('mime') not in ('image/jpeg', 'image/png', 'image/webp'):
        raise ValueError('Candidate is not a supported raster photo')
    metadata = {k: plain(v.get('value', '')) for k, v in info.get('extmetadata', {}).items()
                if isinstance(v, dict)}
    license_name = metadata.get('LicenseShortName', '').replace(' ', '-').upper()
    if license_name == 'CC0':
        license_name = 'CC0-1.0'
    license_url = metadata.get('LicenseUrl', '').replace('http://', 'https://', 1)
    if license_name == 'PUBLIC-DOMAIN':
        # A machine-readable assertion is a candidate only, never proof.
        # The complete file source and jurisdiction-specific basis must be
        # checked and explicitly recorded at review time.
        if metadata.get('Copyrighted', '').casefold() not in ('false', 'no'):
            raise ValueError('Public domain status not confirmed by metadata')
    elif not license_matches(license_name, license_url):
        raise ValueError('License not explicitly permitted or URL mismatch: ' + license_name[:80])
    creator = metadata.get('Artist', '')
    attribution = metadata.get('Attribution', '')
    if not creator or creator.casefold() in ('unknown', 'anonymous', 'uncredited'):
        raise ValueError('Missing or unknown creator')
    if attribution and attribution != creator:
        creator += '; attribution: ' + attribution
    if len(creator) > 800:
        raise ValueError('Creator attribution needs manual clarification')
    # Personality rights may apply to an identified person; show the warning to
    # the reviewer, and never publish as endorsement. Unknown restrictions stop.
    # CommonsMetadata returns an array of the documented restriction keyword
    # classes (without the restriction- prefix). A personality warning remains
    # explicitly visible to the reviewer; no general permission is inferred.
    raw_restrictions = info.get('extmetadata', {}).get('Restrictions', {}).get('value', '')
    allowed_restrictions = {'personality', 'personality rights', 'personalityrights'}
    if isinstance(raw_restrictions, list):
        tokens = [plain(token).casefold() for token in raw_restrictions]
    elif isinstance(raw_restrictions, str):
        tokens = [plain(raw_restrictions).casefold()] if plain(raw_restrictions) else []
    else:
        raise ValueError('Unexpected Commons Restrictions format')
    if any(token not in allowed_restrictions for token in tokens):
        raise ValueError('Additional restrictions need separate manual review')
    restrictions = '; '.join(tokens)
    if metadata.get('DeletionReason'):
        raise ValueError('Commons deletion warning needs separate review')
    guard_text = ' '.join(metadata.get(field, '') for field in ('Categories', 'Credit', 'Permission')).casefold()
    if any(term in guard_text for term in RISKY_PROVENANCE):
        raise ValueError('Commons provenance flagged for further review')
    thumb = info.get('thumburl', '')
    if not valid_source_url(thumb, IMAGE_HOSTS) or min(info.get('thumbwidth', 0), info.get('thumbheight', 0)) < 256:
        raise ValueError('No usable sufficiently large thumbnail')
    p = urllib.parse.urlparse(thumb)
    thumb = urllib.parse.urlunparse(p._replace(query=''))  # Remove analytics params, not license metadata.
    source = info.get('descriptionurl', '')
    if not valid_source_url(source, ('commons.wikimedia.org',)) or not urllib.parse.urlparse(source).path.startswith('/wiki/File:'):
        raise ValueError('Unverified Commons source URL')
    title = page['title'].removeprefix('File:')
    return {**row, 'title': title, 'source': source, 'thumbnail_source': thumb,
            'creator': creator, 'license': license_name, 'license_url': LICENSES[license_name],
            'commons_pageid': page['pageid'], 'commons_sha1': info['sha1'], 'commons_timestamp': info['timestamp'],
            'description': metadata.get('ImageDescription', '')[:2048], 'credit': metadata.get('Credit', '')[:2048],
            'restrictions': restrictions, 'copyrighted': metadata.get('Copyrighted', ''), 'categories': metadata.get('Categories', '')[:4096],
            'checked': dt.date.today().isoformat()}


def chunks(seq, amount):
    for start in range(0, len(seq), amount):
        yield seq[start:start + amount]


def collect(client, work, first, last, priority=None, retry_restrictions=False, retry_licenses=False, alternates=None, retry_identities=False, supplement=None, identity_map_path=None):
    ranking = json.loads((work / 'ranking.json').read_text())
    rows = ranking['entries']
    if len(rows) > MAX_CANDIDATES or any(not QID.fullmatch(r['wikidata']) for r in rows):
        raise ValueError('Invalid ranking snapshot')
    ranking_sha256 = digest(ranking)
    rows = [dict(row, ranking_sha256=ranking_sha256) for row in rows]
    if supplement:
        # Distinguish editorial additions from a measured popularity ranking.
        # Useful artists can be omitted from the sitelink proxy; never label
        # an editorial addition as rank 1,001 or invent a score.
        extra = json.loads(Path(supplement).read_text(encoding='utf-8'))
        if not isinstance(extra, list) or not 1 <= len(extra) <= 1000 or any(
                not isinstance(e, dict) or not isinstance(e.get('wikidata'), str)
                or not QID.fullmatch(e['wikidata']) or not isinstance(e.get('reason'), str)
                or not 0 < len(e['reason']) <= 300 for e in extra):
            raise ValueError('Editorial supplements require exact QID and specific reason')
        ids = {e['wikidata'] for e in extra}
        if len(ids) != len(extra) or ids & {row['wikidata'] for row in rows}:
            raise ValueError('Editorial supplement duplicates a ranked or supplemental identity')
        rows = [{'rank':None, 'wikidata':e['wikidata'], 'editorial_order':i+1, 'editorial_reason':e['reason']}
                for i,e in enumerate(extra)]
    folder = work / 'candidates'
    folder.mkdir(exist_ok=True)
    alternate_map = None
    if alternates:
        alternate_map = json.loads(Path(alternates).read_text(encoding='utf-8'))
        if (not isinstance(alternate_map, dict) or not alternate_map or len(alternate_map) > 1000
                or any(not isinstance(qid, str) or not QID.fullmatch(qid) or not isinstance(title, str)
                       or not title.startswith('File:') or not title.lower().endswith(('.jpg', '.jpeg', '.png', '.webp'))
                       or any(ch in title for ch in ('|','\n','\r')) for qid,title in alternate_map.items())):
            raise ValueError('Provide a mapping from exact ranked QIDs to proposed Commons File: titles')
        if set(alternate_map) - {row['wikidata'] for row in rows}:
            raise ValueError('Alternate mapping must refer to the current ranked identities')
    identity_map = None
    if identity_map_path:
        identity_map = json.loads(Path(identity_map_path).read_text(encoding='utf-8'))
        if (not isinstance(identity_map, dict) or set(identity_map) - {row['wikidata'] for row in rows}
                or any(not isinstance(choice, dict) or set(choice) != {'artist','musicbrainz','source'}
                       or not isinstance(choice['artist'], str) or not key(choice['artist'])
                       or not isinstance(choice['musicbrainz'], str) or not MBID.fullmatch(choice['musicbrainz'])
                       or choice['source'] != f"https://musicbrainz.org/artist/{choice['musicbrainz']}"
                       for choice in identity_map.values())):
            raise ValueError('Identity selection must cite exact MusicBrainz linked identity and artist name')
    def cached_identity_selection_missing(current):
        return current.get('status') == 'skipped' and current.get('reason') == 'Identity/image missing or ambiguous in Wikidata' and 'Identity/image missing or ambiguous in Wikidata' not in current.get('previous_rejections', [])
    def pending(row):
        path = folder / (row['wikidata'] + '.json')
        if alternate_map is not None:
            if row['wikidata'] not in alternate_map:
                return False
            if not path.exists():
                return True
            current = json.loads(path.read_text(encoding='utf-8'))
            identity = current.get('candidate') or current.get('identity') or {}
            return identity.get('commons_title') != alternate_map[row['wikidata']] or (identity_map and row['wikidata'] in identity_map and cached_identity_selection_missing(current))
        if not path.exists():
            return True
        if retry_restrictions or retry_licenses or retry_identities:
            cached = json.loads(path.read_text(encoding='utf-8'))
            if cached.get('status') != 'skipped':
                return False
            reason = cached.get('reason', '')
            prior = cached.get('previous_rejections', [])
            return ((retry_restrictions and reason == 'Additional restrictions need separate manual review'
                     and reason not in prior)
                    or (retry_licenses and reason.startswith('License not explicitly permitted or URL mismatch')
                        and (not any(old.startswith('License not explicitly permitted or URL mismatch') for old in prior)
                             or (reason.rsplit(': ',1)[-1] in LICENSES and reason not in prior)))
                    or (retry_identities and reason == 'Missing confirmed artist label or valid MusicBrainz ID'
                        and reason not in prior))
        return False
    selected = [r for r in rows if (supplement or first <= r['rank'] <= last) and pending(r)]
    if priority:
        ordered = json.loads(Path(priority).read_text(encoding='utf-8'))
        if not isinstance(ordered, list) or any(not isinstance(qid, str) or not QID.fullmatch(qid) for qid in ordered) or len(set(ordered)) != len(ordered):
            raise ValueError('Priority must be a JSON list of unique QIDs')
        priority_order = {qid: i for i, qid in enumerate(ordered)}
        selected.sort(key=lambda row: (priority_order.get(row['wikidata'], len(ordered)), row['rank'] or row.get('editorial_order', 0)))
    for batch in chunks(selected, 20):
        resolved = resolve(client, batch, alternate_map, identity_map)
        titles = [r['commons_title'] for r, failure in resolved if failure is None]
        # Shared P18 files across two identities must never produce two rows.
        duplicate_titles = {title for title, count in Counter(titles).items() if count > 1}
        pages = {p['title']: p for p in client.commons(list(dict.fromkeys(titles)))} if titles else {}
        for row, failure in resolved:
            path = folder / (row['wikidata'] + '.json')
            history = []
            if path.exists():
                prior = json.loads(path.read_text(encoding='utf-8'))
                history = prior.get('previous_rejections', []) + [prior.get('reason', 'prior candidate')]
                if alternate_map:
                    # Retain exact prior metadata/bytes for audit and review
                    # recovery; never overwrite a hash-bound prior source.
                    backup = work / 'previous-candidates' / row['wikidata'] / digest(prior)
                    backup.mkdir(parents=True, exist_ok=True)
                    write_json(backup / path.name, prior)
                    prior_image = folder / (row['wikidata'] + '.image')
                    if prior_image.exists():
                        (backup / prior_image.name).write_bytes(prior_image.read_bytes())
            if failure is None:
                try:
                    if row['commons_title'] in duplicate_titles:
                        raise ValueError('Shared P18 image; identity needs manual review')
                    page=pages[row['commons_title']]
                    wider=wider_thumbnail_if_needed(page)
                    if wider is not None:
                        replacements=client.commons([row['commons_title']],thumb_width=wider)
                        if len(replacements)!=1:
                            raise ValueError('No unique larger Commons thumbnail')
                        replacement=replacements[0]
                        if (replacement.get('title')!=page.get('title') or not replacement.get('imageinfo')
                                or replacement['imageinfo'][0].get('sha1')!=page['imageinfo'][0].get('sha1')):
                            raise ValueError('Commons source changed while resolving portrait thumbnail')
                        page=replacement
                    data = candidate_metadata(row, page)
                    blob = client.request(data['thumbnail_source'], limit=MAX_SOURCE_IMAGE, accept='image/*')
                    from PIL import Image
                    import io
                    with Image.open(io.BytesIO(blob)) as img:
                        if img.width * img.height > 8_000_000 or min(img.size) < 256 or getattr(img, 'is_animated', False):
                            raise ValueError('Unexpected thumbnail dimensions or animation')
                        img.verify()
                    (folder / (row['wikidata'] + '.image')).write_bytes(blob)
                    data['image_sha256'] = sha(blob)
                    write_json(path, {'status': 'needs_review', 'candidate': data, 'metadata_sha256': digest(data), 'previous_rejections': history})
                    print(row['rank'], row['artist'], 'saved for review', flush=True)
                    continue
                except (KeyError, ValueError, OSError) as exc:
                    # Service refusals/timeouts are not missing photos. Stop and
                    # allow the maintainer to resume from cached successful rows.
                    if isinstance(exc, urllib.error.HTTPError) and exc.code == 404:
                        pass
                    elif isinstance(exc, (urllib.error.URLError, TimeoutError)):
                        raise
                    failure = str(exc)
            write_json(path, {'status': 'skipped', 'reason': failure, 'identity': row, 'previous_rejections': history})
            print(row['rank'], row.get('artist', row['wikidata']), failure, flush=True)


def display_rgb(image):
    from PIL import ImageOps
    image = ImageOps.exif_transpose(image)
    # Some archival scans are 16-bit monochrome PNGs. Converting I;16
    # directly to RGB clamps values >255 to white and destroys the portrait.
    # Preserve the full documented 16-bit range instead of normalizing a
    # particular person's contrast. Other ordinary raster modes use RGB.
    if image.mode.startswith('I;16'):
        image = image.convert('I').point(lambda value: value / 257).convert('L')
    return image.convert('RGB')


def credit_markdown_text(value):
    """Keep public source credits literal, never executable Markdown/HTML."""
    return re.sub(r'([\\`*_{}\[\]<>#!|])', r'\\\1', str(value)).replace('\r',' ').replace('\n',' ')


def build(work, reviews, output, pilot=None, aliases=None):
    from PIL import Image, ImageOps
    import io
    entries = []
    assets = {}
    audit_records = []
    if pilot:
        for row, path in verify(pilot):
            entries.append(row)
            assets[row['file']] = path.read_bytes()
            audit_records.append({'artist':row['artist'], 'wikidata':row['wikidata'], 'origin':'existing individually reviewed pilot manifest', 'asset_sha256':row['sha256']})
    approval_rows = json.loads(Path(reviews).read_text())['approved']
    for approval in approval_rows:
        qid = approval['wikidata']
        if not QID.fullmatch(qid):
            raise ValueError('Invalid review identity')
        raw = json.loads((work / 'candidates' / (qid + '.json')).read_text())
        if raw.get('status') != 'needs_review':
            raise ValueError('Only collected candidates can be reviewed')
        row = raw['candidate']
        if any(term in (' '.join(str(row.get(field,'')) for field in ('categories','credit'))).casefold() for term in RISKY_PROVENANCE):
            raise ValueError('Cached source has a Commons provenance warning; acquire a clearer source')
        if digest(row) != raw['metadata_sha256'] or approval['metadata_sha256'] != digest(row):
            raise ValueError('Candidate metadata changed after review')
        blob = (work / 'candidates' / (qid + '.image')).read_bytes()
        if len(blob) > MAX_SOURCE_IMAGE or sha(blob) != row['image_sha256'] or approval['image_sha256'] != sha(blob):
            raise ValueError('Candidate image changed after review')
        if any(approval.get(field) is not True for field in ('identity_confirmed','license_confirmed','noncopyright_rights_reviewed')):
            raise ValueError('Review must confirm identity, license and noncopyright context')
        pd_basis = approval.get('public_domain_basis', '')
        if row['license'] == 'PUBLIC-DOMAIN' and (not isinstance(pd_basis, str) or not pd_basis.strip() or len(pd_basis) > 500 or row.get('copyrighted', '').casefold() not in ('false', 'no')):
            raise ValueError('Public domain needs independent rights basis (including applicable jurisdictions), not API metadata alone')
        name = approval.get('artist', row['artist'])
        reason = approval['review_note'].strip()
        if not reason or not isinstance(name, str) or not key(name) or not re.fullmatch(r'\d{4}-\d{2}-\d{2}', approval['reviewed']):
            raise ValueError('Review needs exact local name, date and reason')
        if any(row['wikidata'] == old['wikidata'] or row['musicbrainz'] == old['musicbrainz'] or key(name) == key(old['artist']) for old in entries):
            raise ValueError('Duplicate reviewed artist identity/name')
        with Image.open(io.BytesIO(blob)) as image:
            # Creative Commons notices must not disappear when converting a
            # photograph. Preserve only original EXIF Artist and Copyright
            # fields (not location, device ID, time or other personal data).
            # They are source metadata, not a substitute for reviewed credits.
            source_exif = image.getexif()
            attribution_exif = Image.Exif()
            for tag in (315, 33432):
                value = source_exif.get(tag)
                if value is not None:
                    if not isinstance(value, (str, bytes)) or len(value) > 1024:
                        raise ValueError('Embedded source copyright/artist notice needs manual review')
                    stripped = value.strip('\x00 \t\n\r') if isinstance(value, str) else value.strip(b'\x00 \t\n\r')
                    if stripped:
                        attribution_exif[tag] = value
            image = display_rgb(image)
            fit = approval.get('fit', 'crop')
            data = io.BytesIO()
            if fit in ('contain', 'group-crop'):
                # Preserve all identifiable group members in a neutral inset.
                # The optional rectangular group crop can exclude an unrelated
                # interviewer or empty space after explicit source review.
                if fit == 'contain':
                    if 'crop' in approval:
                        raise ValueError('Specify either contain or crop, not both')
                    prefix = f'Entire {image.width}×{image.height} source retained; '
                else:
                    xy = approval.get('crop')
                    if not isinstance(xy,list) or len(xy)!=4 or any(type(n) is not int for n in xy):
                        raise ValueError('An explicit reviewed rectangular group crop is required')
                    x,y,w,h = xy
                    if min(x,y)<0 or min(w,h)<128 or x+w>image.width or y+h>image.height:
                        raise ValueError('Invalid reviewed group crop')
                    prefix = f'Cropped group rectangle {w}×{h} at ({x}, {y}) from {image.width}×{image.height} source; '
                    image = image.crop((x,y,x+w,y+h))
                inset = ImageOps.contain(image, (224, 224), Image.Resampling.LANCZOS)
                square = Image.new('RGB', (256, 256), '#202020')
                square.paste(inset, ((256 - inset.width) // 2, (256 - inset.height) // 2))
                changes = (prefix + f'resized proportionally to {inset.width}×{inset.height}, '
                           'centered on 256×256 neutral background, converted to WebP and removed non-credit metadata. ')
            elif fit == 'crop':
                xy = approval['crop']
                if not isinstance(xy, list) or len(xy) != 4 or any(type(n) is not int for n in xy):
                    raise ValueError('An explicit reviewed square crop is required')
                x, y, w, h = xy
                if min(x, y) < 0 or w != h or w < 128 or x + w > image.width or y + h > image.height:
                    raise ValueError('Invalid reviewed crop')
                square = image.crop((x, y, x + w, y + h)).resize((256, 256), Image.Resampling.LANCZOS)
                changes = f'Cropped square {w}×{h} at ({x}, {y}) from {image.width}×{image.height} source; resized to 256×256, converted to WebP and removed non-credit metadata. '
            else:
                raise ValueError('Invalid portrait fitting choice')
            square.save(data, format='WEBP', quality=82, method=6, **({'exif': attribution_exif.tobytes()} if attribution_exif else {}))
            if attribution_exif:
                changes += 'Original embedded Artist/Copyright notice fields retained. '
            if '-SA-' in row['license']:
                changes += f'Derivative retains {row["license"]}. '
            if row['license'] == 'PUBLIC-DOMAIN':
                changes += 'Public domain basis: ' + pd_basis + ' '
            if row.get('restrictions'):
                changes += 'Original file notes personality rights; contextual identification only, not promotional endorsement. '
            changes += 'No artist endorsement implied.'
        # Preserve the Commons API creator and allow a reviewer to add an exact
        # credit statement found on the full source page (e.g. photographer for
        # a publication account). Never substitute an unverified creator.
        extra_credit = approval.get('additional_credit', '')
        # Some required archive/photographer citations include long exact
        # original-file URLs. Preserve rather than truncate them; the full
        # creator field is still bounded by the importer's 1024-char limit.
        if not isinstance(extra_credit, str) or len(extra_credit) > 512 or '\n' in extra_credit:
            raise ValueError('Invalid supplementary photographer attribution')
        creator = row['creator'] + ('; ' + extra_credit.strip() if extra_credit.strip() else '')
        filename = qid.lower() + '.webp'
        assets[filename] = data.getvalue()
        audit_records.append({'artist':name, 'wikidata':qid, 'origin':'source candidate review',
                              'candidate':row, 'approval':approval, 'metadata_sha256':digest(row),
                              'asset_sha256':sha(data.getvalue())})
        entries.append({k: row[k] for k in ('wikidata', 'musicbrainz', 'title', 'creator', 'source', 'thumbnail_source', 'license', 'license_url')} |
            {'artist': name, 'creator': creator, 'file': filename, 'sha256': sha(data.getvalue()), 'changes': changes,
             'reviewed': approval['reviewed'], 'review_note': reason} |
            ({'public_domain_basis': pd_basis} if row['license'] == 'PUBLIC-DOMAIN' else {}))
    if aliases:
        mapping = json.loads(Path(aliases).read_text(encoding='utf-8'))
        by_qid = {row['wikidata']: row for row in entries}
        if (not isinstance(mapping, dict) or set(mapping) - by_qid.keys()
                or any(not isinstance(item, dict) or set(item) != {'aliases','alias_source'}
                       for item in mapping.values())):
            raise ValueError('Alias mapping must refer to exact reviewed pack identities')
        for qid, item in mapping.items():
            by_qid[qid].update(item)
        for record in audit_records:
            if record['wikidata'] in mapping:
                record['reviewed_aliases'] = mapping[record['wikidata']]
    if not entries or len(entries) > 1000:
        raise ValueError('Review output must contain 1–1000 artist portraits')
    output.mkdir(parents=True, exist_ok=False)
    for name, blob in assets.items():
        (output / name).write_bytes(blob)
    entries.sort(key=lambda row: key(row['artist']))
    write_json(output / 'manifest.json', {'version': 1, 'entries': entries})
    # Only reviewed candidate metadata/approval records are included; not raw
    # downloads, rejected images, or any unreviewed sources.
    audit_records.sort(key=lambda row: key(row['artist']))
    write_json(output / 'ACQUISITION-REVIEW.json', {'version':1, 'entries':audit_records})
    notices = ['# Optional Yam artist portraits — image licenses', '',
               'Yam code remains MIT; each image has its own license and credit. '
               'These portraits identify musicians in a private music library, not endorsements. '
               'Other rights may apply. Check original Commons pages before public distribution.', '']
    for row in entries:
        artist,title,creator,changes=(credit_markdown_text(row[k]) for k in ('artist','title','creator','changes'))
        notices.append(f'- **{artist}** — {title}, {creator}. '
                       f'[Original file](<{row["source"]}>) · [{row["license"]}](<{row["license_url"]}>). '
                       f'{changes} [Wikidata](https://www.wikidata.org/wiki/{row["wikidata"]}) · '
                       f'[MusicBrainz](https://musicbrainz.org/artist/{row["musicbrainz"]}).')
    (output / 'CREDITS.md').write_text('\n'.join(notices) + '\n', encoding='utf-8')
    verify(output)
    print(f'Verified reviewed pack: {len(entries)} portraits, {sum(len(v) for v in assets.values()):,} bytes')



def regional_chart_coverage(reviewed, roster):
    """Classify exact reviewed identities against the original 50-act roster."""
    artists = roster.get('artists', [])
    if len(artists) != 50 or len({row.get('artist') for row in artists}) != 50:
        raise ValueError('Regional chart roster must contain exactly 50 distinct artist names')
    chart_ids = {row['wikidata'] for row in artists if row.get('wikidata')}
    chart_mbids = {row['musicbrainz'] for row in artists if row.get('musicbrainz')}
    chart_rows = [row for row, _ in reviewed if row['wikidata'] in chart_ids or row['musicbrainz'] in chart_mbids]
    chart_qids = {row['wikidata'] for row in chart_rows}
    editorial_rows = [row for row, _ in reviewed if row['wikidata'] not in chart_qids]
    return {'original_chart_roster_size': 50,
            'original_chart_verified': [row['artist'] for row in chart_rows],
            'editorial_additional_verified': [row['artist'] for row in editorial_rows],
            'methodology': 'Exact Wikidata or MusicBrainz identity match against chart-backed 50-act priority roster; extra editorial names are not original chart matches.'}


def archive(core, output, supplement=None, regional_chart_roster=None):
    """Produce a deterministic ZIP of reviewed output only, not raw candidates."""
    core, output = Path(core), Path(output)
    if output.exists() or output.is_symlink():
        raise ValueError('Refuse to replace an existing portrait bundle')
    verify_bundle(core, supplement)
    parts = [('core', core)] + ([('hungary', Path(supplement))] if supplement else [])
    files = {}
    counts = {}
    mapping_counts = {}
    regional_coverage = None
    if regional_chart_roster and not supplement:
        raise ValueError('Regional chart roster requires a regional supplement')
    for prefix, root in parts:
        reviewed = verify(root)
        counts[prefix] = len(reviewed)
        mapping_counts[prefix] = sum(1+len(row.get('aliases',[])) for row,_ in reviewed)
        if prefix == 'hungary' and regional_chart_roster:
            roster = json.loads(Path(regional_chart_roster).read_text(encoding='utf-8'))
            regional_coverage = regional_chart_coverage(reviewed, roster)
        expected = {'manifest.json', 'CREDITS.md', 'ACQUISITION-REVIEW.json'} | {path.name for _, path in reviewed}
        if {path.name for path in root.iterdir()} != expected:
            raise ValueError('Reviewed pack contains missing or unexpected files')
        if any(path.is_symlink() or not path.is_file() or path.stat().st_nlink != 1 for path in root.iterdir()):
            raise ValueError('Unsafe reviewed pack file')
        audit = json.loads((root / 'ACQUISITION-REVIEW.json').read_text(encoding='utf-8'))
        rows = audit.get('entries', [])
        if audit.get('version') != 1 or len(rows) != len(reviewed):
            raise ValueError('Acquisition audit does not match the reviewed manifest')
        by_qid = {item.get('wikidata'): item for item in rows}
        if len(by_qid) != len(rows):
            raise ValueError('Duplicate acquisition audit identity')
        for row, path in reviewed:
            record = by_qid.get(row['wikidata'])
            if not record or record.get('artist') != row['artist'] or record.get('asset_sha256') != row['sha256']:
                raise ValueError('Acquisition audit and asset hash mismatch')
            if record.get('origin') == 'source candidate review':
                candidate, approval = record.get('candidate', {}), record.get('approval', {})
                if (digest(candidate) != record.get('metadata_sha256')
                    or digest(candidate) != approval.get('metadata_sha256')
                    or candidate.get('image_sha256') != approval.get('image_sha256')
                    or candidate.get('wikidata') != row['wikidata']
                    or any(approval.get(flag) is not True for flag in ('identity_confirmed','license_confirmed','noncopyright_rights_reviewed'))):
                    raise ValueError('Missing or inconsistent exact candidate source review')
            elif record.get('origin') != 'existing individually reviewed pilot manifest':
                raise ValueError('Unknown acquisition audit provenance')
        for item in sorted(expected):
            files[f'{prefix}/{item}'] = (root / item).read_bytes()
    instructions = ['# Yam offline portrait bundle', '', f"Core portraits: {counts['core']}"]
    if supplement:
        instructions.append(f"Hungarian regional portraits: {counts['hungary']}")
    if regional_coverage:
        chart = len(regional_coverage['original_chart_verified'])
        editorial = len(regional_coverage['editorial_additional_verified'])
        instructions += [f'Original Hungarian chart-priority roster verified: {chart}/50',
                         f'Additional verified Hungarian editorial artists: {editorial}',
                         'See REGIONAL-COVERAGE.json for exact verified artist lists.']
        files['REGIONAL-COVERAGE.json'] = (json.dumps(regional_coverage, ensure_ascii=False, indent=2) + '\n').encode('utf-8')
    instructions += [
        f'Exact artist-name mappings (including reviewed aliases): {sum(mapping_counts.values())}',
        '', 'These are actual reviewed image counts, not a promised complete top-1000 or top-50 ranking.',
        'Names match exactly after normalization; ambiguous bare names use initials unless an independently confirmed distinctive recording credit is present. Use local manual portrait import for an unmatched artist.',
        'Each image retains its own attribution and license in the pack CREDITS.md and manifest.json.',
        'Contextual identification only; no endorsement. Unknown artists retain the initials fallback.',
        'No network access is required to install or use these locally downloaded images.',
        '', 'Extract the ZIP, then from a compatible Yam source checkout run:',
        '', 'python -m scripts.install_artist_portrait_pack /path/to/core' + (' --supplement /path/to/hungary' if supplement else ''),
        'DATA_DIR=/path/to/yam-data python -m scripts.install_artist_portrait_pack /path/to/core' + (' --supplement /path/to/hungary' if supplement else '') + ' --install',
        '', 'Stop Yam before installation to avoid competing administrator writes.',
        'Existing administrator-supplied photos are preserved.', '',
        'Docker (compatible new build): from the Compose project, stop only Yam, then mount',
        'the extracted bundle read-only for a one-off importer using its existing data volume.',
        'docker compose stop music',
        'docker compose run --rm --no-deps --pull never -v /absolute/path/to/extracted-bundle:/imports:ro music python -m apps.server.portrait_pack /imports/core' + (' --supplement /imports/hungary' if supplement else '') + ' --install',
        'docker compose start music',
        'Do not delete or recreate the persistent data volume.', '',
    ]
    files['README.md'] = '\n'.join(instructions).encode('utf-8')
    # Fixed ZIP metadata, sorted names and exclusive creation make identical
    # audited inputs reproducible and prevent an unexpected overwrite.
    with zipfile.ZipFile(output, 'x', compression=zipfile.ZIP_DEFLATED, compresslevel=9) as bundle:
        for name, blob in sorted(files.items()):
            info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o100644 << 16
            bundle.writestr(info, blob, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    with zipfile.ZipFile(output) as bundle:
        if bundle.testzip() is not None or set(bundle.namelist()) != files.keys():
            raise ValueError('Bundle failed ZIP integrity verification')
    print(f"Verified bundle: {counts}, {output.stat().st_size:,} bytes, SHA-256 {sha(output.read_bytes())}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    for name in ('rank', 'collect'):
        p = sub.add_parser(name)
        p.add_argument('work', type=Path)
        p.add_argument('--contact', required=True)
        p.add_argument('--delay', type=float, default=1.0)
        if name == 'rank':
            p.add_argument('--count', type=int, default=1000, choices=range(1, MAX_CANDIDATES + 1), metavar='1–3000')
            p.add_argument('--recording-artists', action='store_true', help='Filter to MusicBrainz-linked recording artist identities with Spotify identity and existing Commons image; not a streaming popularity rank')
        else:
            p.add_argument('--first', type=int, default=1)
            p.add_argument('--last', type=int, default=50)
            p.add_argument('--priority', type=Path, help='JSON list of QIDs to collect first (does not change ranks)')
            p.add_argument('--editorial-supplement', type=Path, help='Explicit list of exact unranked QIDs with reasons; collected separately, no fabricated popularity rank')
            p.add_argument('--retry-identities', action='store_true', help='Retry a prior missing English label once using exact linked article title')
            p.add_argument('--identity-map', type=Path, help='Explicit same-name MusicBrainz identity chosen from linked IDs, with exact source')
            p.add_argument('--alternate-map', type=Path, help='Explicit QID-to-Commons File: title JSON for alternative candidate sources; prior files retained for audit')
            p.add_argument('--retry-licenses', action='store_true', help='Explicitly review a previous license metadata rejection with updated parsing; never loop')
            p.add_argument('--retry-restrictions', action='store_true', help='Explicitly review a previous restriction reject under updated metadata parsing; never loop')
    p = sub.add_parser('build')
    p.add_argument('work', type=Path)
    p.add_argument('reviews', type=Path)
    p.add_argument('output', type=Path)
    p.add_argument('--pilot', type=Path)
    p.add_argument('--aliases', type=Path, help='Exact reviewed alias list and matching MusicBrainz alias source per QID')
    p = sub.add_parser('archive', help='Package only verified reviewed core and optional regional output')
    p.add_argument('core', type=Path)
    p.add_argument('output', type=Path)
    p.add_argument('--supplement', type=Path)
    p.add_argument('--regional-chart-roster', type=Path, help='Original 50-act chart-backed roster for separate verified chart and editorial counts')
    args = parser.parse_args()
    if args.command == 'archive':
        archive(args.core, args.output, args.supplement, args.regional_chart_roster)
    elif args.command == 'build':
        build(args.work, args.reviews, args.output, args.pilot, args.aliases)
    else:
        client = Client(args.contact, args.delay)
        if args.command == 'rank':
            rank(client, args.work, args.count, args.recording_artists)
        else:
            if not 1 <= args.first <= args.last <= MAX_CANDIDATES:
                parser.error('Collection range must be within 1–3000')
            collect(client, args.work, args.first, args.last, args.priority, args.retry_restrictions, args.retry_licenses, args.alternate_map, args.retry_identities, args.editorial_supplement, args.identity_map)


if __name__ == '__main__':
    main()
