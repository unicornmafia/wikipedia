#!/usr/bin/env python3
"""Convert an enwiki pages-articles-multistream dump into TSV files for LOAD DATA.

Keeps Wikipedia's page_id and rev_id, so the link tables from the SQL dumps
(pagelinks, categorylinks, ...) line up with our pages. One revision per page
(the dump only has the latest one).

Output files (MariaDB LOAD DATA default format: tab-separated, backslash-escaped):
  page.tsv revision.tsv slots.tsv content.tsv text.tsv comment.tsv actor.tsv
  content_models.tsv

Usage: xml2tsv.py DUMP.xml.bz2 INDEX.txt.bz2 OUTDIR [--limit-streams N] [--workers N]
"""
import argparse, bz2, ipaddress, os, random, sys, time, zlib
import xml.etree.ElementTree as ET
from multiprocessing import Pool

NS = "{http://www.mediawiki.org/xml/export-0.11/}"
NOW = time.strftime("%Y%m%d%H%M%S", time.gmtime())
USER_PREFIX = "en>"   # imported usernames have no local account (like importDump --username-prefix)


def esc(b: bytes) -> bytes:
    """Escape bytes for LOAD DATA's default FIELDS ESCAPED BY '\\'."""
    return (b.replace(b"\\", b"\\\\").replace(b"\t", b"\\t")
             .replace(b"\n", b"\\n").replace(b"\0", b"\\0"))


def s(x) -> bytes:
    return esc(str(x).encode("utf-8"))


def ts(iso: str) -> str:   # 2026-11-30T12:34:56Z -> 20261130123456
    return iso.replace("-", "").replace("T", "").replace(":", "").replace("Z", "")


def is_ip(name: str) -> bool:
    try:
        ipaddress.ip_address(name)
        return True
    except ValueError:
        return False


def stream_offsets(index_path):
    offs = []
    last = None
    with bz2.open(index_path, "rt", encoding="utf-8") as f:
        for line in f:
            o = int(line.split(":", 1)[0])
            if o != last:
                offs.append(o)
                last = o
    return offs


def parse_stream(args):
    """Decompress one bz2 stream (~100 pages) and return rows (without actor ids)."""
    path, start, end = args
    with open(path, "rb") as f:
        f.seek(start)
        data = f.read(end - start) if end else f.read()
    xml = bz2.BZ2Decompressor().decompress(data)
    xml = xml.replace(b"</mediawiki>", b"")
    root = ET.fromstring(b"<r xmlns='http://www.mediawiki.org/xml/export-0.11/'>" + xml + b"</r>")
    out = []
    for p in root.iter(NS + "page"):
        ns = int(p.findtext(NS + "ns"))
        title = p.findtext(NS + "title")
        if ns != 0:
            title = title.split(":", 1)[1]
        title = title.replace(" ", "_")
        page_id = int(p.findtext(NS + "id"))
        is_redirect = 1 if p.find(NS + "redirect") is not None else 0
        r = p.find(NS + "revision")
        rev_id = int(r.findtext(NS + "id"))
        parent = r.findtext(NS + "parentid")
        c = r.find(NS + "contributor")
        if c is None or c.get("deleted"):
            actor = "Unknown user"
        elif c.findtext(NS + "ip"):
            actor = c.findtext(NS + "ip")
        else:
            actor = c.findtext(NS + "username") or "Unknown user"
        if not is_ip(actor):
            actor = USER_PREFIX + actor
        minor = 1 if r.find(NS + "minor") is not None else 0
        comment = r.findtext(NS + "comment") or ""
        model = r.findtext(NS + "model") or "wikitext"
        sha1 = r.findtext(NS + "sha1") or ""
        t = r.find(NS + "text")
        text = ((t.text if t is not None else None) or "").encode("utf-8")
        co = zlib.compressobj(6, zlib.DEFLATED, -15)   # raw deflate == PHP gzdeflate ('gzip' flag)
        blob = co.compress(text) + co.flush()
        out.append((page_id, ns, title, is_redirect, rev_id, parent, actor, minor,
                    comment, model, sha1, len(text), blob, ts(r.findtext(NS + "timestamp"))))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dump"); ap.add_argument("index"); ap.add_argument("outdir")
    ap.add_argument("--limit-streams", type=int, default=0)
    ap.add_argument("--workers", type=int, default=max(1, (os.cpu_count() or 2) - 1))
    a = ap.parse_args()
    os.makedirs(a.outdir, exist_ok=True)

    offs = stream_offsets(a.index)
    if a.limit_streams:
        offs = offs[:a.limit_streams + 1]
    jobs = [(a.dump, offs[i], offs[i + 1] if i + 1 < len(offs) else None) for i in range(len(offs))]
    if a.limit_streams:
        jobs = jobs[:a.limit_streams]
    print(f"{len(jobs)} streams, {a.workers} workers", flush=True)

    files = {n: open(os.path.join(a.outdir, n + ".tsv.tmp"), "wb", buffering=8 << 20) for n in
             ("page", "revision", "slots", "content", "text", "comment", "actor", "content_models")}
    actors, models = {}, {}
    next_id = 1      # shared counter for text / content / comment ids (sequential => appends)
    pages = 0
    t0 = time.time()
    with Pool(a.workers) as pool:
        for n, rows in enumerate(pool.imap(parse_stream, jobs, chunksize=4)):
            for (page_id, ns, title, is_redirect, rev_id, parent, actor, minor,
                 comment, model, sha1, size, blob, rts) in rows:
                aid = actors.get(actor)
                if aid is None:
                    aid = actors[actor] = len(actors) + 1
                    files["actor"].write(b"%d\t\\N\t%s\n" % (aid, s(actor)))
                mid = models.get(model)
                if mid is None:
                    mid = models[model] = len(models) + 1
                    files["content_models"].write(b"%d\t%s\n" % (mid, s(model)))
                cid = next_id; next_id += 1
                files["text"].write(b"%d\t%s\tutf-8,gzip\n" % (cid, esc(blob)))
                files["content"].write(b"%d\t%d\t%s\t%d\ttt:%d\n" % (cid, size, s(sha1), mid, cid))
                files["comment"].write(b"%d\t%d\t%s\t\\N\n" % (cid, comment_hash(comment), s(comment)))
                files["slots"].write(b"%d\t1\t%d\t%d\n" % (rev_id, cid, rev_id))
                files["revision"].write(b"%d\t%d\t%d\t%d\t%s\t%d\t0\t%d\t%s\n" % (
                    rev_id, page_id, cid, aid, rts.encode(), minor, size,
                    parent.encode() if parent else b"0"))
                files["page"].write(b"%d\t%d\t%s\t%d\t%d\t%r\t%s\t%s\t%d\t%d\t%s\t\\N\n" % (
                    page_id, ns, s(title), is_redirect, 0 if parent else 1, random.random(),
                    NOW.encode(), NOW.encode(), rev_id, size, s(model)))
                pages += 1
            if n % 2000 == 0:
                el = time.time() - t0
                print(f"{n}/{len(jobs)} streams, {pages} pages, {el/60:.1f} min, "
                      f"eta {el/(n+1)*(len(jobs)-n-1)/60:.0f} min", flush=True)
    for name, f in files.items():
        f.close()
        os.replace(os.path.join(a.outdir, name + ".tsv.tmp"), os.path.join(a.outdir, name + ".tsv"))
    print(f"done: {pages} pages, {len(actors)} actors, models={list(models)} "
          f"in {(time.time()-t0)/60:.1f} min", flush=True)


def comment_hash(text: str) -> int:
    """MediaWiki CommentStore::hash(): crc32(text) ^ crc32(data), as signed 32-bit."""
    h = zlib.crc32(text.encode("utf-8")) ^ zlib.crc32(b"")
    return h - (1 << 32) if h >= 0x80000000 else h


if __name__ == "__main__":
    main()
