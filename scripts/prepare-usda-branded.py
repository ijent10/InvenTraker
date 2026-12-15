#!/usr/bin/env python3
"""Stream a USDA branded CSV archive into a resumable local SQLite join."""
import csv,io,json,sqlite3,zipfile,sys,hashlib,time,unicodedata
from pathlib import Path
csv.field_size_limit(16*1024*1024)

def normalize_gtin(value):
    if not isinstance(value,str) or not value.isascii() or not value.isdigit() or len(value) not in (8,12,13,14): return None
    total=sum(int(c)*(3 if i%2==0 else 1) for i,c in enumerate(reversed(value[:-1])))
    return value.zfill(14) if (10-total%10)%10==int(value[-1]) else None

def rows(z,filename):
    name=next(n for n in z.namelist() if n.endswith('/'+filename))
    with z.open(name) as f:
        yield from csv.DictReader(io.TextIOWrapper(f,encoding='utf-8-sig',newline=''))

def prepare(archive,output):
    output=Path(output);output.mkdir(parents=True,exist_ok=True)
    c=sqlite3.connect(output/'prepared.sqlite');c.execute('PRAGMA journal_mode=WAL');c.execute('PRAGMA synchronous=NORMAL');c.execute('PRAGMA cache_size=-65536')
    c.executescript('CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY,value TEXT); CREATE TABLE IF NOT EXISTS foods (id INTEGER PRIMARY KEY,name TEXT,publication TEXT,branded TEXT,gtin TEXT,rank TEXT,nutrients TEXT);')
    meta=lambda k:c.execute('SELECT value FROM meta WHERE key=?',(k,)).fetchone()
    def done(k,value): c.execute('INSERT OR REPLACE INTO meta VALUES (?,?)',(k,json.dumps(value)));c.commit()
    def progress(stage,n): print(json.dumps({'stage':stage,'rows':n}),flush=True)
    archive=Path(archive)
    hasher=hashlib.sha256()
    with archive.open('rb') as source:
        for chunk in iter(lambda:source.read(1024*1024),b''):hasher.update(chunk)
    digest=hasher.hexdigest()
    previous=meta('source_sha256')
    if previous and json.loads(previous[0])!=digest: raise ValueError('Archive differs from prepared import')
    done('source_sha256',digest)
    with zipfile.ZipFile(archive) as z:
        done('archive',{'filename':archive.name,'bytes':archive.stat().st_size,'files':[{'name':x.filename,'bytes':x.file_size,'crc32':f'{x.CRC:08x}'} for x in z.infolist()]})
        if not meta('food_complete'):
            batch=[];n=0
            for r in rows(z,'food.csv'):
                if r['data_type']!='branded_food': continue
                batch.append((int(r['fdc_id']),r['description'],r['publication_date']));n+=1
                if len(batch)==10000:
                    c.executemany('INSERT INTO foods(id,name,publication) VALUES (?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,publication=excluded.publication',batch);c.commit();batch=[]
                    if n%100000==0:progress('food',n)
            c.executemany('INSERT INTO foods(id,name,publication) VALUES (?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,publication=excluded.publication',batch);done('food_complete',n);progress('food_complete',n)
        if not meta('branded_complete'):
            batch=[];n=0
            for r in rows(z,'branded_food.csv'):
                gtin=normalize_gtin(r['gtin_upc'])
                rank=max(r['modified_date'] or '0000-00-00',r['available_date'] or '0000-00-00')+'|'+r['fdc_id'].zfill(12)
                batch.append((json.dumps(r,separators=(',',':')),gtin,rank,int(r['fdc_id'])));n+=1
                if len(batch)==10000:
                    c.executemany('UPDATE foods SET branded=?,gtin=?,rank=? WHERE id=?',batch);c.commit();batch=[]
                    if n%100000==0:progress('branded',n)
            c.executemany('UPDATE foods SET branded=?,gtin=?,rank=? WHERE id=?',batch);done('branded_complete',n);done('rank_v2',True);progress('branded_complete',n)
        done('nutrient_definitions',list(rows(z,'nutrient.csv')))
        if not meta('nutrients_complete'):
            current=None;values={};batch=[];n=0;groups=0
            def flush_group():
                if current is not None: batch.append((json.dumps(values,separators=(',',':')),current))
            for r in rows(z,'food_nutrient.csv'):
                ident=int(r['fdc_id'])
                if ident!=current:
                    flush_group();groups+=1;current=ident;values={}
                # Retain the original numeric text, nutrient ID, and measurement provenance.
                values[r['nutrient_id']]={k:v for k,v in r.items() if k not in ('fdc_id','nutrient_id') and v!=''}
                n+=1
                if len(batch)>=10000:
                    c.executemany("UPDATE foods SET nutrients=json_patch(COALESCE(nutrients,'{}'),?) WHERE id=?",batch);c.commit();batch=[]
                if n%2000000==0:progress('nutrients',n)
            flush_group();c.executemany("UPDATE foods SET nutrients=json_patch(COALESCE(nutrients,'{}'),?) WHERE id=?",batch);done('nutrients_complete',n);progress('nutrients_complete',n)
        if not meta('rank_v2'):
            c.execute("UPDATE foods SET rank=MAX(COALESCE(NULLIF(json_extract(branded,'$.modified_date'),''),'0000-00-00'), COALESCE(NULLIF(json_extract(branded,'$.available_date'),''),'0000-00-00')) || '|' || printf('%012d',id) WHERE branded IS NOT NULL")
            c.execute("DELETE FROM meta WHERE key='selection_complete'");done('rank_v2',True)
        if not meta('selection_complete'):
            c.executescript('CREATE INDEX IF NOT EXISTS food_gtin_rank ON foods(gtin,rank); DROP TABLE IF EXISTS selected; CREATE TABLE selected AS SELECT a.id,a.gtin FROM foods a WHERE a.gtin IS NOT NULL AND a.branded IS NOT NULL AND a.name IS NOT NULL AND a.name != "" AND NOT EXISTS (SELECT 1 FROM foods b WHERE b.gtin=a.gtin AND b.rank>a.rank); CREATE UNIQUE INDEX selected_gtin ON selected(gtin); CREATE UNIQUE INDEX selected_id ON selected(id);');done('selection_complete',True)
        stats={'foodRows':json.loads(meta('food_complete')[0]),'brandedRows':json.loads(meta('branded_complete')[0]),'nutrientRows':json.loads(meta('nutrients_complete')[0]),'validBarcodeRows':c.execute('SELECT COUNT(*) FROM foods WHERE gtin IS NOT NULL AND branded IS NOT NULL').fetchone()[0],'uniqueCatalogProducts':c.execute('SELECT COUNT(*) FROM selected').fetchone()[0],'unmatchedBarcodeRows':c.execute('SELECT COUNT(*) FROM foods WHERE gtin IS NULL AND branded IS NOT NULL').fetchone()[0]}
        manifest={'sourceSha256':digest,'source':json.loads(meta('archive')[0]),'stats':stats,'nutrientDefinitions':json.loads(meta('nutrient_definitions')[0]),'selection':'newest effective modified/available date, then FDC ID for each valid GTIN; barcode strings preserve leading zeroes'}
        (output/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n');print(json.dumps({'stage':'prepared',**stats}),flush=True)
    c.close()

if __name__=='__main__':prepare(sys.argv[1],sys.argv[2])
