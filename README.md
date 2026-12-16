# Wikipedia mirror on MediaWiki

A full MediaWiki copy of English Wikipedia (current revisions only, no history), on the
swarm: **https://wikipedia.marshbot.com** (public, through the nginx proxy on macross) or
**http://10.10.0.10:8889/wiki/** on the LAN. The read-only Kiwix mirror is separate
(`swarm-infra/home.yml`, port 8888).

## Layout

| What | Where |
|---|---|
| Stack (`db` MariaDB 11.8, `mediawiki` 1.47) | `wiki.yml`, deployed as `wiki`, pinned to myrrdin |
| DB hot tables (page, revision, categorylinks, linktarget, ...) | SSD: `/srv/wikidb/mysql` (150G LV `ubuntu-vg/wikidb`) |
| DB bulky tables (text, pagelinks, templatelinks, objectcache) | NAS drive: `/mnt/nas/mediawiki/db-hdd` (InnoDB `DATA DIRECTORY`) |
| Dumps / import TSVs / index sort space | `/mnt/nas/mediawiki/{dumps,stage,db-tmp}` |
| Secrets | swarm secrets `wiki_db_password`, `wiki_db_root_password`, `wiki_secret_key` |

Images aren't stored: InstantCommons shows them from Wikimedia Commons (needs internet).
Full-text search forwards to the Kiwix mirror; title search works locally.

## First-time setup

1. `sudo bash setup-ssd.sh` – creates and mounts the SSD volume.
2. `./download-dumps.sh 20261201` – ~60G from your.org (fastest mirror from here), verified.
3. `./start-import.sh` – deploys the stack and runs `import/load.sh all` in the background.
   Follow `/mnt/nas/mediawiki/load.log`. The 20261201 run took ~2.5 days of machine time
   (convert 50 min, text 3 h, pagelinks and templatelinks ~4 h each to sort and ~4 h each
   to load, indexes ~12 h).
4. After it finishes:
   - remove the `zz-import.cnf` mount from `wiki.yml` (fast but not crash-safe), then
     `docker stack deploy -c wiki.yml wiki`;
   - create an admin:
     `docker exec -it $(docker ps -qf name=wiki_mediawiki) php maintenance/run.php createAndPromote --sysop --bureaucrat Admin`

## How the import works (`import/load.sh`)

MediaWiki's own importer renumbers pages and would take weeks, so instead:

- `xml2tsv.py` turns `pages-articles-multistream.xml.bz2` into TSVs for page / revision /
  slots / content / text / comment / actor, keeping Wikipedia's page and revision IDs.
  Usernames get an `en>` prefix (no local accounts), text is stored gzip-compressed.
- Link and category tables come straight from Wikimedia's SQL dumps (`sqlfilter.py` drops their
  DDL and names the columns), so no `refreshLinks` is needed. The page table is built from the
  XML so every page has its revision.
- `pagelinks` and `templatelinks` (1.7B and 1.5B rows, on the hard drive) are not in primary-key
  order in the dumps, and random inserts into them crawl at the drive's ~400 IOPS (pagelinks
  was half done after 25 h). They're turned into TSVs, sorted by primary key and loaded with
  `LOAD DATA` instead, which is all appends.
- `externallinks` is skipped (same problem, and only Special:LinkSearch uses it).
- `reconcile`: the XML dump takes days to write, so pages moved or deleted meanwhile show up
  with stale titles (two IDs with one title breaks the unique index). Titles are taken from
  `page.sql.gz`, a later snapshot that matches the link tables, and pages it lacks are dropped
  (886 of 26M in 20261201).
- `finish` writes `site_stats` itself: `initSiteStats` counts articles by joining page with
  pagelinks, which runs past Swarm's ~15 min idle-connection cutoff and dies.
- Secondary indexes are dropped before loading and rebuilt at the end (sorted, much faster).
- Steps: `schema prepare convert load_tsv load_sql reconcile indexes finish`. Each leaves
  `stage/.done-<step>`; re-running `load.sh all` resumes. To start over: `docker stack rm wiki`,
  empty `/srv/wikidb/mysql`, `/mnt/nas/mediawiki/db-hdd` and `/mnt/nas/mediawiki/stage`.

## Gotchas found while testing

- WikiHiero (`<hiero>` hieroglyphs; now switched off in favour of HieroFont) isn't in the image: it's cloned (own git repo, ignored by this one;
  local branch `unicode-1.47`, based on REL1_47) into
  `mediawiki/extensions/WikiHiero` and mounted. It builds image URLs with a lowercase
  `wikihiero` folder, so `apache-wiki.conf` has an alias for that.

- `$wgUseImageMagick` must stay `true`: the image has no GD, and with no scaler MediaWiki shows
  full-size Commons originals instead of thumbnails.
- Wikibase isn't installed. `mediawiki/extensions/MirrorStubs` (ours, mounted) provides a
  `mw.wikibase` that has no data, a do-nothing `{{#coordinates:}}` (GeoData), and CSS that hides
  `.error` / `.scribunto-error` output, which here nearly always means "value only on Wikidata".
  Infobox fields that come only from Wikidata are simply missing. Real citation errors
  (`.cs1-visible-error`) stay visible, as on Wikipedia. TitleBlacklist is loaded only for
  `mw.ext.TitleBlacklist` (Module:Effective protection level).
- First view of a big article takes 15–30 s (parsing); after that it's served from the parser cache.
- Swarm restarts every task on myrrdin if its heartbeat to the manager stalls under heavy disk
  load; that killed one load mid-table. The dispatcher heartbeat was raised to 20 s
  (`docker swarm update --dispatcher-heartbeat 20s`).

## Keeping it current (not set up yet)

Wikimedia publishes daily "adds-changes" dumps (`/other/incr/enwiki/`), and EventStreams has
every edit live. Either could feed a job that re-imports changed pages.
