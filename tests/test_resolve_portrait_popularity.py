"""No-network tests for the exact aggregate-chart identity resolver."""
import pytest
from scripts.resolve_portrait_popularity import CHART_SOURCE, chart_rows, resolve_batch, resolve_chart


def chart():
    return {'source':CHART_SOURCE,'payload':{'range':'year','offset':0,'count':1000,'from_ts':1,'to_ts':2,
        'artists':[{'artist_name':f'Artist {i}','artist_mbid':f'{i:08x}-0000-0000-0000-000000000000','listen_count':1000-i} for i in range(1000)]}}


class FakeClient:
    def __init__(self):self.calls=[]
    def sparql(self,query):
        self.calls.append(query)
        def row(m,q):return {'mbid':{'value':m},'artist':{'value':'http://www.wikidata.org/entity/'+q}}
        return [row('00000000-0000-0000-0000-000000000000','Q123'),row('00000001-0000-0000-0000-000000000000','Q234'),row('00000001-0000-0000-0000-000000000000','Q345')]


def test_exact_unique_only_and_cached(tmp_path):
    c=chart(); rows=chart_rows(c); client=FakeClient(); out=resolve_batch(client,rows[:3]);
    assert [r['wikidata'] for r in out]==['Q123',None,None]
    assert out[1]['wikidata_candidates']==['Q234','Q345']
    f=tmp_path/'resolved.json'; resolve_chart(client,c,f,1,3); assert len(client.calls)==2
    resolve_chart(client,c,f,1,3); assert len(client.calls)==2
    c['payload']['to_ts']=3
    with pytest.raises(ValueError):resolve_chart(client,c,f,1,3)


def test_chart_rejects_duplicate_and_unordered():
    c=chart();c['payload']['artists'][1]['artist_mbid']=c['payload']['artists'][0]['artist_mbid']
    with pytest.raises(ValueError):chart_rows(c)
    c=chart(); c['payload']['artists'][1]['listen_count']=1001
    with pytest.raises(ValueError):chart_rows(c)
    c=chart();c['payload']['artists'][0]['artist_mbid']=None
    assert chart_rows(c)[0]['musicbrainz'] is None
